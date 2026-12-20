package core

import (
	"os"
	"syscall"
)

// 模拟 App 交过来一个独立的 fd（detachFd）
func dupFd(f *os.File) (int64, error) {
	fd, err := syscall.Dup(int(f.Fd()))
	return int64(fd), err
}
