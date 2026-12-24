import Cocoa
import FlutterMacOS
import Testing
import WebKit
@testable import WhySignage_Player

private final class FlippedView: NSView {
  override var isFlipped: Bool { true }
}

private final class UnflippedView: NSView {
  override var isFlipped: Bool { false }
}

private func makeSolidPng(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) -> Data {
  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
  )!
  ctx.setFillColor(
    red: CGFloat(r) / 255.0,
    green: CGFloat(g) / 255.0,
    blue: CGFloat(b) / 255.0,
    alpha: CGFloat(a) / 255.0
  )
  ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let cgImage = ctx.makeImage()!
  let rep = NSBitmapImageRep(cgImage: cgImage)
  return rep.representation(using: .png, properties: [:])!
}

private func makeSolidNSImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) -> NSImage {
  let png = makeSolidPng(width: width, height: height, r: r, g: g, b: b)
  return NSImage(data: png)!
}

private func samplePixelTopLeft(pngData: Data, x: Int, y: Int) -> (r: Int, g: Int, b: Int, a: Int)? {
  guard let rep = NSBitmapImageRep(data: pngData),
        x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh else {
    return nil
  }
  var pixel: [Int] = [0, 0, 0, 0]
  rep.getPixel(&pixel, atX: x, y: y)
  return (r: pixel[0], g: pixel[1], b: pixel[2], a: pixel[3])
}

@MainActor
struct RunnerTests {

  @Test
  func collectsOnlyVisibleDescendantWebViewsInsidePlayerBoundaryWithClipping() {
    let outsideRoot = FlippedView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    let siblingOutsideWebView = WKWebView(frame: NSRect(x: 10, y: 10, width: 200, height: 150))
    outsideRoot.addSubview(siblingOutsideWebView)

    let playerRoot = UnflippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    outsideRoot.addSubview(playerRoot)

    // Hidden WKWebView inside playerRoot must be ignored.
    let hiddenWebView = WKWebView(frame: NSRect(x: 20, y: 20, width: 100, height: 80))
    hiddenWebView.isHidden = true
    playerRoot.addSubview(hiddenWebView)

    // Clipping container in unflipped root: bottom-left (50, 100) size (120, 150)
    // -> top-left in root: x=50, y=300-(100+150)=50, w=120, h=150 (x: 50..170, y: 50..200).
    let clipContainer = FlippedView(frame: NSRect(x: 50, y: 100, width: 120, height: 150))
    playerRoot.addSubview(clipContainer)

    // Child WKWebView extends beyond clipContainer on the right and bottom:
    // frame in clipContainer (flipped): x=20, y=30, w=160, h=160
    // -> unclipped in root top-left: x=70..230, y=80..240
    // -> clipped by clipContainer (50..170, 50..200): x=70..170 (w=100), y=80..200 (h=120)
    // -> further clipped by boundary (x=40, y=60, w=120, h=120 -> x:40..160, y:60..180):
    //    final visible in root top-left: x=70..160 (w=90), y=80..180 (h=100)
    //    in boundary top-left: x=70-40=30, y=80-60=20, w=90, h=100
    //    in webView local top-left: x=0..90, y=0..100
    let activeWebView = WKWebView(frame: NSRect(x: 20, y: 30, width: 160, height: 160))
    clipContainer.addSubview(activeWebView)

    let boundary = CGRect(x: 40, y: 60, width: 120, height: 120)
    let results = MacWebViewSnapshotCompositor.collectVisibleDescendantWebViews(
      in: playerRoot,
      boundaryInRootTopLeft: boundary
    )

    #expect(results.count == 1)
    #expect(results[0].webView === activeWebView)
    #expect(results[0].webView !== siblingOutsideWebView)
    #expect(results[0].region.destinationRectInBoundary == CGRect(x: 30, y: 20, width: 90, height: 100))
    #expect(results[0].region.snapshotRectInWebView == CGRect(x: 0, y: 0, width: 90, height: 100))
  }

  @Test
  func compositesClippedAndScaledWebViewSnapshotIntoFlutterBoundaryPng() async {
    let rootView = FlippedView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    // Boundary covers logical (20, 10, 160, 80); pixelRatio = 0.5 -> base PNG is 80x40 pixels.
    let boundary = MacWebViewSnapshotCompositor.BoundaryRect(x: 20, y: 10, width: 160, height: 80)
    let basePng = makeSolidPng(width: 80, height: 40, r: 10, g: 20, b: 30)

    // WebView at logical (60, 30, 80, 40) in root -> inside boundary at (40, 20, 80, 40) points
    // At 0.5 pixelRatio -> destination pixels x: 20..<60, y: 10..<30 (top-left).
    let webView = WKWebView(frame: NSRect(x: 60, y: 30, width: 80, height: 40))
    rootView.addSubview(webView)

    var capturedConfigRect: CGRect?
    let mergedPng: Data = await withCheckedContinuation { continuation in
      MacWebViewSnapshotCompositor.compositeVisibleWebViews(
        basePngData: basePng,
        rootView: rootView,
        boundary: boundary,
        pixelRatio: 0.5,
        snapshotProvider: { targetWebView, config, done in
          #expect(targetWebView === webView)
          capturedConfigRect = config.rect
          done(makeSolidNSImage(width: 40, height: 20, r: 220, g: 40, b: 60), nil)
        },
        completion: { data in
          continuation.resume(returning: data)
        }
      )
    }

    #expect(capturedConfigRect == CGRect(x: 0, y: 0, width: 80, height: 40))

    // Outside WebView region remains base Flutter pixel color (10, 20, 30).
    let topLeftBg = samplePixelTopLeft(pngData: mergedPng, x: 5, y: 5)
    #expect(topLeftBg != nil)
    #expect(abs((topLeftBg?.r ?? 0) - 10) <= 3)
    #expect(abs((topLeftBg?.g ?? 0) - 20) <= 3)
    #expect(abs((topLeftBg?.b ?? 0) - 30) <= 3)

    let bottomRightBg = samplePixelTopLeft(pngData: mergedPng, x: 75, y: 35)
    #expect(bottomRightBg != nil)
    #expect(abs((bottomRightBg?.r ?? 0) - 10) <= 3)

    // Inside WebView region (x: 20..<60, y: 10..<30) shows composited snapshot color (220, 40, 60).
    let centerWeb = samplePixelTopLeft(pngData: mergedPng, x: 40, y: 20)
    #expect(centerWeb != nil)
    #expect(abs((centerWeb?.r ?? 0) - 220) <= 4)
    #expect(abs((centerWeb?.g ?? 0) - 40) <= 4)
    #expect(abs((centerWeb?.b ?? 0) - 60) <= 4)
  }

  @Test
  func preservesBackToFrontZOrderAndFallsBackCleanlyWithoutWebViews() async {
    let emptyRoot = FlippedView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    let boundary = MacWebViewSnapshotCompositor.BoundaryRect(x: 0, y: 0, width: 100, height: 100)
    let basePng = makeSolidPng(width: 100, height: 100, r: 15, g: 25, b: 35)

    let untouched: Data = await withCheckedContinuation { continuation in
      MacWebViewSnapshotCompositor.compositeVisibleWebViews(
        basePngData: basePng,
        rootView: emptyRoot,
        boundary: boundary,
        pixelRatio: 1.0,
        snapshotProvider: { _, _, done in
          Issue.record("Snapshot provider must not be called when no WKWebView exists")
          done(nil, nil)
        },
        completion: { continuation.resume(returning: $0) }
      )
    }
    #expect(untouched == basePng)

    let backWeb = WKWebView(frame: NSRect(x: 10, y: 10, width: 60, height: 60))
    let frontWeb = WKWebView(frame: NSRect(x: 30, y: 30, width: 60, height: 60))
    emptyRoot.addSubview(backWeb)
    emptyRoot.addSubview(frontWeb)

    let zOrdered: Data = await withCheckedContinuation { continuation in
      MacWebViewSnapshotCompositor.compositeVisibleWebViews(
        basePngData: basePng,
        rootView: emptyRoot,
        boundary: boundary,
        pixelRatio: 1.0,
        snapshotProvider: { view, _, done in
          if view === backWeb {
            done(makeSolidNSImage(width: 60, height: 60, r: 0, g: 200, b: 0), nil)
          } else {
            done(makeSolidNSImage(width: 60, height: 60, r: 0, g: 0, b: 230), nil)
          }
        },
        completion: { continuation.resume(returning: $0) }
      )
    }

    // Non-overlapping backWeb pixel (20, 20) is green; overlapping pixel (45, 45) is frontWeb blue.
    let backOnly = samplePixelTopLeft(pngData: zOrdered, x: 20, y: 20)
    #expect(abs((backOnly?.g ?? 0) - 200) <= 4)
    let overlap = samplePixelTopLeft(pngData: zOrdered, x: 45, y: 45)
    #expect(abs((overlap?.b ?? 0) - 230) <= 4)
    #expect((overlap?.g ?? 255) <= 5)
  }
}
