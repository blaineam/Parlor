import XCTest
@testable import TetherKit

final class PingTests: XCTestCase {
    /// ping() on a connection whose open failed or that was closed must throw promptly, never trap or hang.
    func testPingAfterFailedOpenThrows() async {
        let conn = WebSocketConnection(url: URL(string: "ws://127.0.0.1:1/x")!)
        do { try await conn.start(); XCTFail("open should fail") } catch {}
        let r = await race { try await conn.ping() }
        XCTAssertEqual(r, "threw")
    }

    func testPingAfterCloseThrows() async {
        let conn = WebSocketConnection(url: URL(string: "ws://127.0.0.1:1/x")!)
        _ = try? await conn.start()
        conn.close()
        let r = await race { try await conn.ping() }
        XCTAssertEqual(r, "threw")
    }

    func testConcurrentPingAndCloseDoNotCrash() async {
        for _ in 0..<200 {
            let conn = WebSocketConnection(url: URL(string: "ws://127.0.0.1:1/x")!)
            _ = try? await conn.start()
            async let a: String = race { try await conn.ping() }
            conn.close()
            let r = await a
            XCTAssertEqual(r, "threw")
        }
    }

    private func race(_ op: @escaping @Sendable () async throws -> Void) async -> String {
        await withTaskGroup(of: String.self) { g in
            g.addTask { do { try await op(); return "ok" } catch { return "threw" } }
            g.addTask { try? await Task.sleep(nanoseconds: 3_000_000_000); return "hung" }
            let first = await g.next()!
            g.cancelAll()
            return first
        }
    }
}
