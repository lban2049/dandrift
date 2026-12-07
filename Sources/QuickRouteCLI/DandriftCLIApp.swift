import Darwin
import Foundation
import QuickRouteCore

/// `dft`（兼容别名 `dandrift`）单二进制双模式入口（CLI 模式与 `dft mcp` stdio 服务模式）。
@main
enum DandriftCLIApp {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let runner = AgentCLIRunner()
        let result = await runner.run(arguments: args)

        if !result.stdout.isEmpty {
            try? FileHandle.standardOutput.write(contentsOf: Data(result.stdout.utf8))
        }
        if !result.stderr.isEmpty {
            try? FileHandle.standardError.write(contentsOf: Data(result.stderr.utf8))
        }
        Darwin.exit(result.exitCode)
    }
}
