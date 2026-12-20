package core

import "strings"

// LocalSend v2 协议的数据结构。官方实现见 localsend/localsend 的 packages/core/src/http/dto_v2.rs。

const (
	Port            = 53317
	MulticastGroup  = "224.0.0.167"
	ProtocolVersion = "2.2"
	maxMessageBytes = 16 * 1024 // 文字消息放在 preview 里的上限
	apiPrefix       = "/api/localsend/v2"
)

// DeviceInfo：register、prepare-upload 的 info、组播公告共用。
type DeviceInfo struct {
	Alias       string  `json:"alias"`
	Version     string  `json:"version"`
	DeviceModel *string `json:"deviceModel"`
	DeviceType  *string `json:"deviceType"`
	Fingerprint string  `json:"fingerprint"`
	Port        int     `json:"port,omitempty"`
	Protocol    string  `json:"protocol,omitempty"`
	Download    bool    `json:"download"`
	Announce    *bool   `json:"announce,omitempty"` // 2.0 的组播里有，2.2 去掉了
}

type FileMetadata struct {
	Modified *string `json:"modified,omitempty"`
	Accessed *string `json:"accessed,omitempty"`
}

type FileDto struct {
	ID       string        `json:"id"`
	FileName string        `json:"fileName"`
	Size     int64         `json:"size"`
	FileType string        `json:"fileType"`
	SHA256   *string       `json:"sha256,omitempty"`
	Preview  *string       `json:"preview,omitempty"`
	Metadata *FileMetadata `json:"metadata,omitempty"`
}

type PrepareUploadRequest struct {
	Info  DeviceInfo         `json:"info"`
	Files map[string]FileDto `json:"files"`
}

type PrepareUploadResponse struct {
	SessionID string            `json:"sessionId"`
	Files     map[string]string `json:"files"`
}

// isMessage：只有一个文件、是文字、正文在 preview 里，就是一条文字消息，不用传文件。
func isMessage(files map[string]FileDto) (FileDto, bool) {
	if len(files) != 1 {
		return FileDto{}, false
	}
	for _, f := range files {
		t := strings.ToLower(f.FileType)
		if (t == "text" || strings.HasPrefix(t, "text/")) && f.Preview != nil && f.Size <= maxMessageBytes {
			return f, true
		}
	}
	return FileDto{}, false
}

func ptr[T any](v T) *T { return &v }
