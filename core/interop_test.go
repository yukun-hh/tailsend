package core

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"image"
	"image/png"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// TestInterop 和真的官方 LocalSend 互通：TAILSEND_INTEROP=127.0.0.1:53317 go test -run TestInterop -v
func TestInterop(t *testing.T) {
	target := os.Getenv("TAILSEND_INTEROP")
	if target == "" {
		t.Skip("要设 TAILSEND_INTEROP=主机:端口")
	}
	host, portText, _ := net.SplitHostPort(target)
	port, _ := strconv.Atoi(portText)
	a, aev, _ := testCore(t, "TailSend 测试", Config{DeviceModel: "Go test"})
	a.systemTailnet = true
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	info, fp, err := a.register(ctx, address{Host: host, Port: port, Protocol: "https", Via: "lan"})
	if err != nil {
		t.Fatal("register：", err)
	}
	t.Logf("对方：%s %s 版本 %s 指纹 %s", info.Alias, deref(info.DeviceModel), info.Version, fp)
	a.devices.seen(info, fp, address{Host: host, Port: port, Protocol: "https", Via: "lan"}, "")

	a.SendText(fp, "TailSend 联调：这是一条测试消息", "")
	ev := aev.wait(t, "文字发完", func(ev map[string]any) bool {
		s := ev["state"]
		return ev["type"] == "send" && (s == "done" || s == "failed")
	})
	t.Logf("文字：%v", ev)

	src := filepath.Join(t.TempDir(), "tailsend-test.txt")
	os.WriteFile(src, []byte("TailSend interop test\n"), 0o644)
	files, _ := json.Marshal([]OutFile{{Name: "tailsend-test.txt", Mime: "text/plain", Path: src}})
	a.Send(fp, string(files), "")
	ev = aev.wait(t, "文件发完", func(ev map[string]any) bool {
		s := ev["state"]
		return ev["type"] == "send" && (s == "done" || s == "failed")
	})
	t.Logf("文件：%v", ev)
}

// TestSendAs 用某个已有身份（比如 Mac 版的 ~/Library/Application Support/TailSend/core）给一台设备发测试内容，
// 对方看到的指纹和那个身份一样。TAILSEND_AS=目录 TAILSEND_AS_ALIAS=名字 TAILSEND_TO=tailnetIP:端口[,局域网IP:端口]
func TestSendAs(t *testing.T) {
	dir, to := os.Getenv("TAILSEND_AS"), os.Getenv("TAILSEND_TO")
	if dir == "" || to == "" {
		t.Skip("要设 TAILSEND_AS 和 TAILSEND_TO")
	}
	a, err := NewEngine(dir, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer a.Close()
	aev := newEvents()
	a.emitHook = aev.add
	cfg, _ := json.Marshal(Config{Alias: os.Getenv("TAILSEND_AS_ALIAS"), DeviceModel: "macOS", DeviceType: "desktop"})
	a.SetConfig(string(cfg))
	// 只有目标里有 tailnet 地址才走系统 tailnet。否则这个测试身份会在后台扫 tailnet、
	// 向对方的 tailnet 地址注册，被对方当成“自己的设备”记进信任名单。
	a.systemTailnet = strings.Contains(to, "100.")
	t.Logf("本机指纹 %s", a.id.fingerprint)

	done := func(ev map[string]any) bool {
		s := ev["state"]
		return ev["type"] == "send" && (s == "done" || s == "failed" || s == "canceled")
	}
	img := filepath.Join(t.TempDir(), "tailsend-测试图.png")
	os.WriteFile(img, testPNG(), 0o644)
	files, _ := json.Marshal([]OutFile{{Name: filepath.Base(img), Mime: "image/png", Path: img}})

	for i, target := range strings.Split(to, ",") {
		host, portText, _ := net.SplitHostPort(target)
		port, _ := strconv.Atoi(portText)
		via := "lan"
		if strings.HasPrefix(host, "100.") {
			via = "tailnet"
		}
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		info, fp, err := a.register(ctx, address{Host: host, Port: port, Protocol: "https", Via: via})
		cancel()
		if err != nil {
			t.Fatalf("register %s：%v", target, err)
		}
		t.Logf("对方（%s）：%s 指纹 %s", target, info.Alias, fp[:16])
		a.devices.mu.Lock()
		delete(a.devices.byKey, fp)
		a.devices.mu.Unlock()
		a.devices.seen(info, fp, address{Host: host, Port: port, Protocol: "https", Via: via}, "")

		if i == 0 {
			text := os.Getenv("TAILSEND_TEXT")
			if text == "" {
				text = "TailSend Mac 版测试：经 " + via + " 发的文字"
			}
			a.SendText(fp, text, "")
			t.Logf("文字：%v", aev.wait(t, "文字", done))
		}
		if os.Getenv("TAILSEND_TEXT_ONLY") != "" {
			continue
		}
		a.Send(fp, string(files), "")
		if via == "lan" {
			// 局域网来的平板会弹请求，等人点，最多 2 分钟
			deadline := time.After(2 * time.Minute)
			for {
				select {
				case ev := <-aev.ch:
					if ev["type"] == "send" {
						t.Logf("图片（%s）：%v", via, ev["state"])
					}
					if done(ev) {
						goto next
					}
				case <-deadline:
					t.Logf("图片（%s）：2 分钟没人点，不等了", via)
					goto next
				}
			}
		} else {
			t.Logf("图片（%s）：%v", via, aev.wait(t, "图片", done))
		}
	next:
	}
}

// testPNG：一张 64x64 的蓝色小图。
func testPNG() []byte {
	if os.Getenv("TAILSEND_BIG") != "" {
		// 大一点的图（约 2 MB，随机彩色噪点压不小），看进度条用
		m := image.NewRGBA(image.Rect(0, 0, 760, 760))
		rand.Read(m.Pix)
		for i := 3; i < len(m.Pix); i += 4 {
			m.Pix[i] = 255
		}
		var b bytes.Buffer
		png.Encode(&b, m)
		return b.Bytes()
	}
	m := image.NewRGBA(image.Rect(0, 0, 64, 64))
	for i := range m.Pix {
		if i%4 == 2 || i%4 == 3 {
			m.Pix[i] = 255
		} else if i%4 == 1 {
			m.Pix[i] = 111
		} else {
			m.Pix[i] = 47
		}
	}
	var b bytes.Buffer
	png.Encode(&b, m)
	return b.Bytes()
}
