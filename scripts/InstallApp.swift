import AppKit
import Darwin
import Foundation

let staged = URL(fileURLWithPath: CommandLine.arguments[1])
let destinationDirectory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true).resolvingSymlinksInPath()
let destination = destinationDirectory.appendingPathComponent("ClipShelf.app")
let bundleID = "app.clipshelf.mac"

func posixError(_ operation: String) -> NSError {
    let code = errno
    return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey:
        "\(operation): \(String(cString: strerror(code)))"])
}

func launch(_ app: URL) throws {
    let launcher = Process()
    launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    launcher.arguments = ["-g", app.path]
    try launcher.run()
    launcher.waitUntilExit()
    if launcher.terminationStatus != 0 {
        throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "Could not reopen ClipShelf at \(app.path)"])
    }
}

func install() throws {
    let directory = open(destinationDirectory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard directory >= 0 else { throw posixError("Open installation directory") }
    defer { close(directory) }
    guard flock(directory, LOCK_EX) == 0 else { throw posixError("Lock installation directory") }

    let previousExists = FileManager.default.fileExists(atPath: destination.path)
    if previousExists {
        let values = try destination.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard values.isSymbolicLink != true, Bundle(url: destination)?.bundleIdentifier == bundleID else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "Another item exists at \(destination.path)"])
        }
    }

    let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
        $0.bundleURL?.resolvingSymlinksInPath().path == destination.path && !$0.isTerminated
    }
    for app in running { app.terminate() }
    let deadline = Date().addingTimeInterval(5)
    while running.contains(where: { !$0.isTerminated }) {
        guard Date() < deadline else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "Quit ClipShelf and run the build again."])
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    // An atomic swap puts the previous bundle in the staging directory for cleanup.
    let flags = UInt32(previousExists ? RENAME_SWAP : RENAME_EXCL)
    guard renameatx_np(AT_FDCWD, staged.path, AT_FDCWD, destination.path, flags) == 0 else {
        let error = posixError("Install ClipShelf")
        if !running.isEmpty { try? launch(destination) }
        throw error
    }
    if !running.isEmpty { try launch(destination) }
}

do {
    try install()
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
