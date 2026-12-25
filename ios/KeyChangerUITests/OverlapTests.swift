import XCTest

/// 実験: 操作の後ろにページが透けて見え、固定された部品も隠れない重ね方を探す
final class OverlapTests: XCTestCase {
    func testWays() {
        let shots = ProcessInfo.processInfo.environment["SHOTS"]!
        for way in ["inset", "hide", "safe", "edge"] {
            for (bar, id) in [("wide", "GGGGGGGGGGG"), ("card", "HHHHHHHHHHH")] {
                let app = XCUIApplication()
                app.launchArguments = ["-overlapWay", way, "-overPagePanelIsSmall", "<true/>"]
                app.launchEnvironment = ["SHOTS": shots]
                app.launch()
                let field = app.textFields.firstMatch
                XCTAssertTrue(field.waitForExistence(timeout: 30))
                field.tap()
                field.typeText("https://youtu.be/\(id)")
                app.buttons["開く"].tap()
                XCTAssertTrue(app.webViews.staticTexts["再生できます"].waitForExistence(timeout: 60), app.debugDescription)
                let page = app.webViews.firstMatch
                page.swipeUp()
                sleep(2)
                shoot("\(way)-\(bar)")
                let handle = app.buttons["操作を大きくする"].frame, fixed = page.staticTexts["次の動画の案内"].frame
                print("MEASURE \(way) \(bar): 操作の上 \(handle.minY)、固定の下 \(fixed.maxY)、後ろの色 \(color(at: CGPoint(x: handle.minX + handle.width / 4, y: handle.midY)))")
                for _ in 0..<4 { page.swipeUp() }
                sleep(2)
                print("MEASURE \(way) \(bar): 最後の行の下 \(page.staticTexts["おすすめ 20"].frame.maxY)")
                shoot("\(way)-\(bar)-end")
                app.terminate()
            }
        }
    }

    private func color(at place: CGPoint) -> [UInt8] {
        let image = XCUIScreen.main.screenshot().image, scale = image.scale
        let dot = image.cgImage!.cropping(to: CGRect(x: place.x * scale, y: place.y * scale, width: 1, height: 1))!
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixel
    }

    private func shoot(_ name: String) {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]!).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
