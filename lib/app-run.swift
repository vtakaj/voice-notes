import Darwin
import Foundation

func err(_ s: String) {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
}

func usage() -> Never {
    err("使い方: voice-notes [--pid-file F] [--status-file F] [--log F | --out F --err F | --tty DEV] [--env K=V]... -- コマンド [引数…]")
    exit(64)
}

var pidFile: String?
var statusFile: String?
var logFile: String?
var outFile: String?
var errFile: String?
var ttyDev: String?
var extraEnv: [String] = []
var command: [String] = []
var rest = Array(CommandLine.arguments.dropFirst())
while !rest.isEmpty {
    let a = rest.removeFirst()
    switch a {
    case "--pid-file":
        guard !rest.isEmpty else { usage() }
        pidFile = rest.removeFirst()
    case "--status-file":
        guard !rest.isEmpty else { usage() }
        statusFile = rest.removeFirst()
    case "--log":
        guard !rest.isEmpty else { usage() }
        logFile = rest.removeFirst()
    case "--out":
        guard !rest.isEmpty else { usage() }
        outFile = rest.removeFirst()
    case "--err":
        guard !rest.isEmpty else { usage() }
        errFile = rest.removeFirst()
    case "--tty":
        guard !rest.isEmpty else { usage() }
        ttyDev = rest.removeFirst()
    case "--env":
        guard !rest.isEmpty else { usage() }
        extraEnv.append(rest.removeFirst())
    case "--":
        command = rest
        rest = []
    default:
        usage()
    }
}
guard !command.isEmpty else { usage() }

func writeText(_ text: String, to path: String) {
    let tmp = path + ".tmp"
    guard let fp = fopen(tmp, "w") else { return }
    fputs(text, fp)
    fclose(fp)
    rename(tmp, path)
}

func writeStatus(_ code: Int32) {
    guard let f = statusFile else { return }
    writeText("\(code)\n", to: f)
}

var fa: posix_spawn_file_actions_t? = nil
posix_spawn_file_actions_init(&fa)
if let dev = ttyDev {
    posix_spawn_file_actions_addopen(&fa, 0, dev, O_RDWR, 0)
    posix_spawn_file_actions_adddup2(&fa, 0, 1)
    posix_spawn_file_actions_adddup2(&fa, 0, 2)
} else {
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
    if let log = logFile {
        posix_spawn_file_actions_addopen(&fa, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        posix_spawn_file_actions_adddup2(&fa, 1, 2)
    }
    if let out = outFile {
        posix_spawn_file_actions_addopen(&fa, 1, out, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    }
    if let e = errFile {
        posix_spawn_file_actions_addopen(&fa, 2, e, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    }
}

var attr: posix_spawnattr_t? = nil
posix_spawnattr_init(&attr)
var noMask = sigset_t()
sigemptyset(&noMask)
posix_spawnattr_setsigmask(&attr, &noMask)
var allSignals = sigset_t()
sigfillset(&allSignals)
posix_spawnattr_setsigdefault(&attr, &allSignals)
posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

var env = ProcessInfo.processInfo.environment
for kv in extraEnv {
    guard let i = kv.firstIndex(of: "=") else { usage() }
    env[String(kv[..<i])] = String(kv[kv.index(after: i)...])
}
env["VN_APP"] = "1"
env["VN_APP_BUNDLE"] = Bundle.main.bundlePath
let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
let argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]

var childPid: pid_t = 0
let spawnRC = posix_spawnp(&childPid, command[0], &fa, &attr, argv, envp)
guard spawnRC == 0 else {
    err("エラー: 起動できません: \(command[0]): \(String(cString: strerror(spawnRC)))")
    writeStatus(127)
    exit(127)
}
if let f = pidFile {
    writeText("\(childPid)\n", to: f)
}
for s in [SIGINT, SIGTERM, SIGHUP] {
    signal(s) { sig in kill(childPid, sig) }
}

var status: Int32 = 0
while waitpid(childPid, &status, 0) < 0 {
    if errno != EINTR { break }
}
let code: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
writeStatus(code)
exit(code)
