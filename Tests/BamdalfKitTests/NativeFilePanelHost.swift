import Foundation
import Testing

/// Dismissing a system file panel can stop SwiftPM's AppKit run loop after the
/// test returns. Run that test in its own process and require its full summary.
func runInFilePanelHost(_ test: String) async throws -> Bool {
    let environment = ProcessInfo.processInfo.environment
    guard environment["BAMDALF_TESTING_FILE_PANEL"] != test else { return false }
    let host = try #require(Bundle.main.executableURL)
    var arguments = ["--filter", test, "--testing-library", "swift-testing"]
    if let index = CommandLine.arguments.firstIndex(of: "--test-bundle-path") {
        arguments = ["--test-bundle-path", CommandLine.arguments[index + 1]] + arguments
    }
    let childArguments = arguments
    let (status, log) = try await Task.detached {
        let child = Process()
        child.executableURL = host
        child.arguments = childArguments
        child.environment = environment.merging(["BAMDALF_TESTING_FILE_PANEL": test]) { _, new in new }
        let output = Pipe()
        child.standardOutput = output
        child.standardError = output
        try child.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        child.waitUntilExit()
        return (child.terminationStatus, log)
    }.value
    #expect(status == 0)
    #expect(log.range(of: #"Test run with 1 test( in 1 suite)? passed after "#, options: .regularExpression) != nil,
            "Native dialog host did not complete \(test). Output: \(log)")
    return true
}
