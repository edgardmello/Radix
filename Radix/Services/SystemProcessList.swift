import Darwin
import Foundation

nonisolated struct SystemProcessInfo: Equatable, Sendable {
    let pid: Int32
    let name: String
    let executablePath: String

    nonisolated init(pid: Int32, name: String, executablePath: String) {
        self.pid = pid
        self.name = name
        self.executablePath = executablePath
    }
}

/// Thin wrappers over libproc used by AI usage detection and the live monitor.
nonisolated enum SystemProcessList {
    nonisolated static func allProcesses() -> [SystemProcessInfo] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let byteCount = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let filled = proc_listallpids(&pids, byteCount)
        guard filled > 0 else { return [] }

        var processes: [SystemProcessInfo] = []
        processes.reserveCapacity(Int(filled))
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var nameBuffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
            proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            let name = String(cString: nameBuffer)

            var pathBuffer = [CChar](repeating: 0, count: 4096)
            proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let path = String(cString: pathBuffer)

            guard !name.isEmpty || !path.isEmpty else { continue }
            processes.append(SystemProcessInfo(pid: pid, name: name, executablePath: path))
        }
        return processes
    }

    /// Resident memory and cumulative CPU time for one process, when available.
    nonisolated static func resourceUsage(pid: Int32) -> (residentBytes: UInt64, cpuTimeNanos: UInt64)? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V2, rebound)
            }
        }
        guard result == 0 else { return nil }
        return (usage.ri_resident_size, usage.ri_user_time &+ usage.ri_system_time)
    }

    /// TCP ports the process is listening on, discovered through its socket
    /// file descriptors. Returns an empty array when the descriptors cannot be
    /// inspected (for example for processes owned by another user).
    nonisolated static func listeningTCPPorts(pid: Int32) -> [Int] {
        let listSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard listSize > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](
            repeating: proc_fdinfo(),
            count: Int(listSize) / stride + 1
        )
        let written = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, listSize)
        guard written > 0 else { return [] }

        var ports: Set<Int> = []
        for descriptor in descriptors.prefix(Int(written) / stride)
        where descriptor.proc_fdtype == PROX_FDTYPE_SOCKET {
            var info = socket_fdinfo()
            let infoSize = Int32(MemoryLayout<socket_fdinfo>.stride)
            let read = proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, infoSize)
            guard read == infoSize else { continue }
            let socket = info.psi
            guard socket.soi_type == SOCK_STREAM,
                  socket.soi_family == AF_INET || socket.soi_family == AF_INET6 else { continue }
            let tcp = socket.soi_proto.pri_tcp
            guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport)))
            if port > 0 {
                ports.insert(port)
            }
        }
        return ports.sorted()
    }

    /// Count of TCP sockets in LISTEN state across the whole system, parsed
    /// from netstat. Returns nil when netstat cannot be run.
    nonisolated static func systemListeningTCPCount() -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        process.arguments = ["-an", "-p", "tcp"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let output = String(decoding: data, as: UTF8.self)
        return output.split(separator: "\n").count { $0.contains("LISTEN") }
    }
}