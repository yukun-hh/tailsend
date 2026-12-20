package core

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strconv"
	"sync"
	"time"
)

// 给 App 用的通用 HTTP 下载（比如自己的更新服务器）。地址由 App 传，核心里不写任何地址。
// 连 100.x 时走 tailnet（安卓是进程内的 tsnet，普通 HttpURLConnection 连不到），其他地址走普通网络。

const fetchLimit = 1 << 20 // Fetch 只取小东西（比如 latest.json），最多 1 MB

var errFetchCanceled = errors.New("已取消")

func (c *Engine) httpClient() *http.Client {
	transport := &http.Transport{
		DialContext: func(ctx context.Context, _, addr string) (net.Conn, error) {
			host, portText, err := net.SplitHostPort(addr)
			if err != nil {
				return nil, err
			}
			port, _ := strconv.Atoi(portText)
			return c.dialAddr(ctx, host, port)
		},
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 15 * time.Second,
		IdleConnTimeout:       30 * time.Second,
	}
	return &http.Client{Transport: transport}
}

func (c *Engine) get(ctx context.Context, url string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, fmt.Errorf("地址不对：%v", err)
	}
	res, err := c.httpClient().Do(req)
	if err != nil {
		if errors.Is(err, errOffline) {
			return nil, errOffline
		}
		return nil, err
	}
	if res.StatusCode < 200 || res.StatusCode > 299 {
		res.Body.Close()
		return nil, fmt.Errorf("服务器返回 %s", res.Status)
	}
	return res, nil
}

// Fetch：GET 一个地址，返回内容文本（最多 1 MB）。非 2xx 返回错误。
func (c *Engine) Fetch(url string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	res, err := c.get(ctx, url)
	if err != nil {
		return "", err
	}
	defer res.Body.Close()
	body, err := io.ReadAll(io.LimitReader(res.Body, fetchLimit+1))
	if err != nil {
		return "", err
	}
	if len(body) > fetchLimit {
		return "", fmt.Errorf("内容超过 1 MB")
	}
	return string(body), nil
}

var download struct {
	mu     sync.Mutex
	cancel context.CancelFunc
}

// Download：GET 一个地址，把内容写进 fd（App 用 ParcelFileDescriptor.detachFd() 交过来），写完关掉 fd。
// 非 2xx 返回错误。下载中会发 {"type":"download","got":…,"total":…} 事件（total 不知道时是 -1）。
// 同一时间只下一个；CancelDownload 可以取消。
func (c *Engine) Download(url string, fd int64) error {
	f := os.NewFile(uintptr(fd), "download")
	if f == nil {
		return fmt.Errorf("文件描述符不对")
	}
	defer f.Close()

	ctx, cancel := context.WithCancel(context.Background())
	download.mu.Lock()
	if download.cancel != nil {
		download.cancel()
	}
	download.cancel = cancel
	download.mu.Unlock()
	defer func() {
		download.mu.Lock()
		cancel()
		download.cancel = nil
		download.mu.Unlock()
	}()

	res, err := c.get(ctx, url)
	if err != nil {
		if ctx.Err() != nil {
			return errFetchCanceled
		}
		return err
	}
	defer res.Body.Close()

	total := res.ContentLength
	var got int64
	last := time.Time{}
	buf := make([]byte, 256<<10)
	for {
		n, rerr := res.Body.Read(buf)
		if n > 0 {
			if _, werr := f.Write(buf[:n]); werr != nil {
				return fmt.Errorf("写文件失败：%v", werr)
			}
			got += int64(n)
			if time.Since(last) > 300*time.Millisecond {
				last = time.Now()
				c.emit(map[string]any{"type": "download", "got": got, "total": total})
			}
		}
		if rerr == io.EOF {
			break
		}
		if rerr != nil {
			if ctx.Err() != nil {
				return errFetchCanceled
			}
			return rerr
		}
	}
	if total >= 0 && got != total {
		return fmt.Errorf("没下完（%d / %d 字节）", got, total)
	}
	c.emit(map[string]any{"type": "download", "got": got, "total": got, "done": true})
	_ = f.Sync() // 管道之类不支持 Sync，忽略
	return nil
}

// CancelDownload：取消正在进行的 Download（它会返回“已取消”）。
func (c *Engine) CancelDownload() {
	download.mu.Lock()
	defer download.mu.Unlock()
	if download.cancel != nil {
		download.cancel()
	}
}
