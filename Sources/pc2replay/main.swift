import Foundation
import TelemetryCore

// Usage: swift run pc2replay <capture.pc2rec> [--quiet]
// Replays an uncompressed .pc2rec capture through PacketDecoder + LapTracker
// and prints the same summary as tools/pc2_analyze.py.

let arguments = Array(CommandLine.arguments.dropFirst())
let quiet = arguments.contains("--quiet")
let paths = arguments.filter { !$0.hasPrefix("--") }

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

guard let path = paths.first else {
    fail("usage: pc2replay <capture.pc2rec> [--quiet]", code: 2)
}

let url = URL(fileURLWithPath: path)
do {
    let capture = try CaptureFile(contentsOf: url)
    let result = replay(capture)
    if !quiet {
        let report = result.formattedReport(fileName: path) + "\n"
        FileHandle.standardOutput.write(Data(report.utf8))
    }
    if result.unsupportedTotal > 0 {
        fail("error: \(result.unsupportedTotal) unsupported packet(s); is the game set to UDP Protocol Version = Project CARS 1?", code: 1)
    }
} catch {
    fail("error: \(error)", code: 1)
}
