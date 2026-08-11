package systemupdate

import "syscall"

// syscallStatfs and syscallStatfsCall wrap syscall.Statfs
// so checkDiskSpace compiles on Linux (Raspberry Pi).
type syscallStatfs = syscall.Statfs_t

// syscallStatfsCall wraps syscall.Statfs so checkDiskSpace compiles on
// Linux (Raspberry Pi). A var (not a plain func) so tests can inject a
// fake result without needing a real disk in a specific state.
var syscallStatfsCall = func(path string, stat *syscall.Statfs_t) error {
	return syscall.Statfs(path, stat)
}
