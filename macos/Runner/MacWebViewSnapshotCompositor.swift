import Cocoa
import WebKit

/// Privacy-preserving snapshot compositor that strictly limits native `WKWebView`
/// capture to visible descendant views inside the player's Flutter root view and
/// composites them onto the already-captured Flutter `RepaintBoundary` PNG.
///
/// Never uses `CGWindowListCreateImage`, `ScreenCaptureKit`, desktop/window APIs,
/// or any view outside the player's own `FlutterViewController.view` hierarchy.
enum MacWebViewSnapshotCompositor {
  typealias SnapshotProvider = (
    _ webView: WKWebView,
    _ configuration: WKSnapshotConfiguration,
    _ completion: @escaping (NSImage?, Error?) -> Void
  ) -> Void

  struct BoundaryRect: Equatable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

    var cgRect: CGRect {
      CGRect(x: x, y: y, width: width, height: height)
    }

    var isValid: Bool {
      x.isFinite && y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
    }

    static func from(dictionary: [String: Any]) -> BoundaryRect? {
      guard
        let x = (dictionary["x"] as? NSNumber)?.doubleValue,
        let y = (dictionary["y"] as? NSNumber)?.doubleValue,
        let width = (dictionary["width"] as? NSNumber)?.doubleValue,
        let height = (dictionary["height"] as? NSNumber)?.doubleValue
      else {
        return nil
      }
      let rect = BoundaryRect(
        x: CGFloat(x),
        y: CGFloat(y),
        width: CGFloat(width),
        height: CGFloat(height)
      )
      return rect.isValid ? rect : nil
    }
  }

  struct WebViewRegion: Equatable {
    /// Visible intersection in `WKWebView` local points (top-left origin, matching `WKSnapshotConfiguration.rect`).
    let snapshotRectInWebView: CGRect
    /// Clipped destination rect in Flutter boundary local points (top-left origin).
    let destinationRectInBoundary: CGRect
  }

  struct CapturedOverlay {
    let cgImage: CGImage
    let destinationRectInBoundary: CGRect
  }

  /// Collects visible descendant `WKWebView` instances strictly beneath `rootView`
  /// in back-to-front painting order, together with their clipped visible rect.
  static func collectVisibleDescendantWebViews(
    in rootView: NSView,
    boundaryInRootTopLeft: CGRect
  ) -> [(webView: WKWebView, region: WebViewRegion)] {
    guard
      boundaryInRootTopLeft.width > 0,
      boundaryInRootTopLeft.height > 0,
      !rootView.isHidden,
      rootView.alphaValue > 0.001,
      rootView.bounds.width > 0,
      rootView.bounds.height > 0
    else {
      return []
    }

    let rootClip = CGRect(
      x: 0,
      y: 0,
      width: rootView.bounds.width,
      height: rootView.bounds.height
    ).intersection(boundaryInRootTopLeft)
    guard !rootClip.isNull, !rootClip.isEmpty, rootClip.width >= 0.5, rootClip.height >= 0.5 else {
      return []
    }

    var collected: [(webView: WKWebView, region: WebViewRegion)] = []
    traverse(
      view: rootView,
      rootView: rootView,
      ancestorClipInRootTopLeft: rootClip,
      boundaryOriginInRootTopLeft: boundaryInRootTopLeft.origin,
      into: &collected
    )
    return collected
  }

  /// Converts a rect in `view`'s local coordinate space into `rootView`'s top-left logical coordinate space.
  static func rectInRootTopLeft(of localRect: CGRect, from view: NSView, rootView: NSView) -> CGRect {
    let inRoot = rootView.convert(localRect, from: view)
    if rootView.isFlipped {
      return inRoot
    }
    let flippedY = rootView.bounds.height - inRoot.maxY
    return CGRect(x: inRoot.minX, y: flippedY, width: inRoot.width, height: inRoot.height)
  }

  /// Converts a rect in `rootView`'s top-left logical coordinate space into `webView`'s top-left coordinate space
  /// suitable for `WKSnapshotConfiguration.rect`.
  static func rectInWebViewTopLeft(from rootTopLeftRect: CGRect, rootView: NSView, webView: NSView) -> CGRect {
    let rootNativeRect: CGRect
    if rootView.isFlipped {
      rootNativeRect = rootTopLeftRect
    } else {
      let nativeY = rootView.bounds.height - rootTopLeftRect.maxY
      rootNativeRect = CGRect(
        x: rootTopLeftRect.minX,
        y: nativeY,
        width: rootTopLeftRect.width,
        height: rootTopLeftRect.height
      )
    }
    let inWeb = webView.convert(rootNativeRect, from: rootView)
    if webView.isFlipped {
      return inWeb
    }
    let topLeftY = webView.bounds.height - inWeb.maxY
    return CGRect(x: inWeb.minX, y: topLeftY, width: inWeb.width, height: inWeb.height)
  }

  private static func traverse(
    view: NSView,
    rootView: NSView,
    ancestorClipInRootTopLeft: CGRect,
    boundaryOriginInRootTopLeft: CGPoint,
    into collected: inout [(webView: WKWebView, region: WebViewRegion)]
  ) {
    guard !view.isHidden, view.alphaValue > 0.001 else {
      return
    }
    let viewBounds = view.bounds
    guard viewBounds.width > 0, viewBounds.height > 0 else {
      return
    }

    let viewRectInRoot = rectInRootTopLeft(of: viewBounds, from: view, rootView: rootView)
    let currentClip = ancestorClipInRootTopLeft.intersection(viewRectInRoot)
    guard !currentClip.isNull, !currentClip.isEmpty, currentClip.width >= 0.5, currentClip.height >= 0.5 else {
      return
    }

    if let webView = view as? WKWebView {
      let rawSnapRect = rectInWebViewTopLeft(from: currentClip, rootView: rootView, webView: webView)
      let webBoundsTopLeft = CGRect(x: 0, y: 0, width: webView.bounds.width, height: webView.bounds.height)
      let snapRect = rawSnapRect.intersection(webBoundsTopLeft)
      if !snapRect.isNull, !snapRect.isEmpty, snapRect.width >= 0.5, snapRect.height >= 0.5 {
        let destInBoundary = CGRect(
          x: currentClip.minX - boundaryOriginInRootTopLeft.x,
          y: currentClip.minY - boundaryOriginInRootTopLeft.y,
          width: currentClip.width,
          height: currentClip.height
        )
        collected.append((
          webView: webView,
          region: WebViewRegion(
            snapshotRectInWebView: snapRect,
            destinationRectInBoundary: destInBoundary
          )
        ))
      }
      // Do not descend into WKWebView private subviews.
      return
    }

    for subview in view.subviews {
      traverse(
        view: subview,
        rootView: rootView,
        ancestorClipInRootTopLeft: currentClip,
        boundaryOriginInRootTopLeft: boundaryOriginInRootTopLeft,
        into: &collected
      )
    }
  }

  /// Captures visible descendant `WKWebView` snapshots inside `rootView` and composites them onto `basePngData`.
  /// Must be invoked on the main thread. Calls `completion` on the main thread with composited PNG bytes
  /// (or original `basePngData` when no visible `WKWebView` descendants exist or snapshotting fails).
  static func compositeVisibleWebViews(
    basePngData: Data,
    rootView: NSView,
    boundary: BoundaryRect,
    pixelRatio: CGFloat,
    snapshotProvider: @escaping SnapshotProvider = defaultSnapshotProvider,
    completion: @escaping (Data) -> Void
  ) {
    assert(Thread.isMainThread, "MacWebViewSnapshotCompositor must run on the main thread")
    guard boundary.isValid, !basePngData.isEmpty else {
      completion(basePngData)
      return
    }

    let targets = collectVisibleDescendantWebViews(
      in: rootView,
      boundaryInRootTopLeft: boundary.cgRect
    )
    guard !targets.isEmpty else {
      completion(basePngData)
      return
    }

    let effectiveScale = max(0.1, min(4.0, pixelRatio.isFinite && pixelRatio > 0 ? pixelRatio : 1.0))
    let group = DispatchGroup()
    var capturedByIndex = [Int: CapturedOverlay]()

    for (index, item) in targets.enumerated() {
      group.enter()
      let config = WKSnapshotConfiguration()
      config.rect = item.region.snapshotRectInWebView
      if #available(macOS 10.15, *) {
        config.afterScreenUpdates = false
      }
      let targetPixelWidth = max(1.0, (item.region.snapshotRectInWebView.width * effectiveScale).rounded())
      let backingScale = item.webView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0
      let safeBacking = backingScale > 0 ? backingScale : 1.0
      config.snapshotWidth = NSNumber(value: Double(max(1.0, targetPixelWidth / safeBacking)))

      var finished = false
      let completeOnce: (NSImage?) -> Void = { image in
        guard !finished else { return }
        finished = true
        if let image = image,
           let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
          capturedByIndex[index] = CapturedOverlay(
            cgImage: cgImage,
            destinationRectInBoundary: item.region.destinationRectInBoundary
          )
        }
        group.leave()
      }

      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1500)) {
        completeOnce(nil)
      }

      snapshotProvider(item.webView, config) { image, _ in
        if Thread.isMainThread {
          completeOnce(image)
        } else {
          DispatchQueue.main.async {
            completeOnce(image)
          }
        }
      }
    }

    group.notify(queue: .main) {
      let orderedOverlays = (0..<targets.count).compactMap { capturedByIndex[$0] }
      guard !orderedOverlays.isEmpty else {
        completion(basePngData)
        return
      }
      if let merged = renderCompositePng(
        basePngData: basePngData,
        boundarySizePoints: CGSize(width: boundary.width, height: boundary.height),
        overlays: orderedOverlays
      ) {
        completion(merged)
      } else {
        completion(basePngData)
      }
    }
  }

  private static func defaultSnapshotProvider(
    webView: WKWebView,
    configuration: WKSnapshotConfiguration,
    completion: @escaping (NSImage?, Error?) -> Void
  ) {
    webView.takeSnapshot(with: configuration, completionHandler: completion)
  }

  /// Composites `overlays` onto `basePngData` at the exact scaled & clipped pixel coordinates
  /// within the Flutter boundary PNG.
  static func renderCompositePng(
    basePngData: Data,
    boundarySizePoints: CGSize,
    overlays: [CapturedOverlay]
  ) -> Data? {
    guard
      boundarySizePoints.width > 0,
      boundarySizePoints.height > 0,
      !overlays.isEmpty,
      let baseRep = NSBitmapImageRep(data: basePngData),
      let baseCg = baseRep.cgImage
    else {
      return nil
    }

    let pixelW = baseCg.width
    let pixelH = baseCg.height
    guard pixelW > 0, pixelH > 0 else {
      return nil
    }

    let colorSpace = baseCg.colorSpace ?? (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
      data: nil,
      width: pixelW,
      height: pixelH,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    ) else {
      return nil
    }

    let fullPixelRect = CGRect(x: 0, y: 0, width: CGFloat(pixelW), height: CGFloat(pixelH))
    ctx.interpolationQuality = .high
    ctx.draw(baseCg, in: fullPixelRect)

    let scaleX = CGFloat(pixelW) / boundarySizePoints.width
    let scaleY = CGFloat(pixelH) / boundarySizePoints.height

    for overlay in overlays {
      let destPts = overlay.destinationRectInBoundary
      let destPxTopLeft = CGRect(
        x: destPts.minX * scaleX,
        y: destPts.minY * scaleY,
        width: destPts.width * scaleX,
        height: destPts.height * scaleY
      ).intersection(fullPixelRect)
      guard !destPxTopLeft.isNull, !destPxTopLeft.isEmpty, destPxTopLeft.width >= 1.0, destPxTopLeft.height >= 1.0 else {
        continue
      }
      // Convert from top-left pixel coordinates to CoreGraphics bottom-left pixel coordinates.
      let cgDestRect = CGRect(
        x: destPxTopLeft.minX,
        y: CGFloat(pixelH) - destPxTopLeft.maxY,
        width: destPxTopLeft.width,
        height: destPxTopLeft.height
      )
      ctx.saveGState()
      ctx.clip(to: cgDestRect)
      ctx.draw(overlay.cgImage, in: cgDestRect)
      ctx.restoreGState()
    }

    guard let outCg = ctx.makeImage() else {
      return nil
    }
    let outRep = NSBitmapImageRep(cgImage: outCg)
    return outRep.representation(using: .png, properties: [:])
  }
}
