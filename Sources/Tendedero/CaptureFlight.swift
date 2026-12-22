import AppKit
import QuartzCore

/// Reads where on screen a screenshot was taken. macOS stores the captured
/// area on the file, in global points with the origin at the top left of
/// the main display. Returned in AppKit screen coordinates.
func captureRect(of url: URL) -> CGRect? {
    let name = "com.apple.metadata:kMDItemScreenCaptureGlobalRect"
    let data: Data? = url.withUnsafeFileSystemRepresentation { path in
        guard let path else { return nil }
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buffer = Data(count: size)
        let read = buffer.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        return read == size ? buffer : nil
    }
    guard let data,
          let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [NSNumber],
          values.count == 4, let main = NSScreen.screens.first else { return nil }
    let x = CGFloat(truncating: values[0]), y = CGFloat(truncating: values[1])
    let w = CGFloat(truncating: values[2]), h = CGFloat(truncating: values[3])
    guard w > 2, h > 2 else { return nil }
    return CGRect(x: x, y: main.frame.maxY - y - h, width: w, height: h)
}

/// The capture lifting off the screen and flying up to the line. It turns
/// into the hanging card on the way: it shrinks, tilts into place and grows
/// its glass frame and clip, so there is nothing left to change on landing.
@MainActor
final class CaptureFlight {
    static let duration: CFTimeInterval = 0.65
    /// How high the gentle arc rises halfway, in points.
    private static let arc: CGFloat = 30

    private let window: NSWindow
    private let container = CALayer()
    private let paper = CALayer()
    private let photo = CALayer()
    private let clip = CALayer()

    private var from: CGRect = .zero
    private var to: CGRect = .zero
    private var tilt: CGFloat = 0
    private var paperRadius: CGFloat = Frame.photoRadius
    private var footerHeight: CGFloat = 0
    private var falling = false
    private var duration: CFTimeInterval = CaptureFlight.duration
    private var start: CFTimeInterval = 0
    private var timer: Timer?
    private var completion: () -> Void = {}
    private var lastPathWidth: CGFloat = -1
    private var lastPathHeight: CGFloat = -1
    private var lastPathRadius: CGFloat = -1
    private(set) var flightToken: UInt64 = 0
    private(set) var isActive = false
    var photoContents: Any? { photo.contents }

    private static var current: [CaptureFlight] = []
    private static var pool: [CaptureFlight] = []

    /// Captures flying to the line right now. Each one holds a large image,
    /// so in a burst of captures only a couple fly and the rest drop in.
    static var flightsInProgress: Int { current.filter { !$0.falling }.count }
    static var fallsInProgress: Int { current.filter(\.falling).count }

    private static func obtain(
        image: CGImage,
        from: CGRect,
        to: CGRect,
        tilt: CGFloat,
        pinned: Bool,
        paperRadius: CGFloat,
        footerHeight: CGFloat,
        screen: NSScreen
    ) -> CaptureFlight {
        if let reused = pool.popLast() {
            reused.configure(image: image, from: from, to: to, tilt: tilt, pinned: pinned,
                             paperRadius: paperRadius, footerHeight: footerHeight, screen: screen)
            return reused
        }
        return CaptureFlight(image: image, from: from, to: to, tilt: tilt, pinned: pinned,
                             paperRadius: paperRadius, footerHeight: footerHeight, screen: screen)
    }

    func recycle() {
        guard isActive else { return }
        isActive = false
        flightToken &+= 1
        timer?.invalidate()
        timer = nil
        photo.contents = nil
        clip.contents = nil
        completion = {}
        window.orderOut(nil)
        Self.current.removeAll { $0 === self }
        if !Self.pool.contains(where: { $0 === self }), Self.pool.count < 4 {
            Self.pool.append(self)
        }
    }

    func updateImage(_ image: CGImage, token: UInt64) {
        guard isActive, flightToken == token else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        photo.contents = image
        CATransaction.commit()
    }

    /// - Parameters:
    ///   - from: the captured area, in screen coordinates.
    ///   - to: the card's frame on the line, in screen coordinates, unrotated.
    ///   - tilt: the card's resting tilt in degrees, clockwise, as SwiftUI uses.
    @discardableResult
    static func fly(
        image: CGImage,
        from: CGRect,
        to: CGRect,
        tilt: CGFloat,
        pinned: Bool = false,
        paperRadius: CGFloat = Frame.photoRadius,
        footerHeight: CGFloat = 0,
        on screen: NSScreen,
        completion: @escaping () -> Void
    ) -> CaptureFlight {
        let flight = obtain(image: image, from: from, to: to, tilt: tilt, pinned: pinned,
                            paperRadius: paperRadius, footerHeight: footerHeight, screen: screen)
        flight.falling = false
        flight.duration = CaptureFlight.duration
        current.append(flight)
        flight.completion = { [weak flight] in
            completion()
            guard let flight else { return }
            current.removeAll { $0 === flight }
        }
        flight.run()
        return flight
    }

    /// A discarded card falling off the line, drawn over the whole screen so
    /// it is never cut by the line's strip. Same motion as the app always had:
    /// 520 points down, tilting further, fading, 0.55 s ease in.
    static func fall(
        image: CGImage,
        card: CGRect,
        tilt: CGFloat,
        pinned: Bool = false,
        paperRadius: CGFloat = Frame.photoRadius,
        footerHeight: CGFloat = 0,
        on screen: NSScreen
    ) {
        let flight = obtain(image: image, from: card, to: card, tilt: tilt, pinned: pinned,
                            paperRadius: paperRadius, footerHeight: footerHeight, screen: screen)
        flight.falling = true
        flight.duration = 0.55
        current.append(flight)
        flight.completion = { [weak flight] in
            guard let flight else { return }
            current.removeAll { $0 === flight }
        }
        flight.run()
    }

    private init(
        image: CGImage,
        from: CGRect,
        to: CGRect,
        tilt: CGFloat,
        pinned: Bool,
        paperRadius: CGFloat,
        footerHeight: CGFloat,
        screen: NSScreen
    ) {
        window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let host = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        host.wantsLayer = true
        window.contentView = host

        container.anchorPoint = CGPoint(x: 0.5, y: 1)   // the card's top center
        container.shadowRadius = 9
        container.shadowOffset = CGSize(width: 0, height: -4)

        paper.borderWidth = 0.85

        photo.contentsGravity = .resizeAspectFill
        photo.masksToBounds = true

        clip.contentsGravity = .resize
        clip.shadowRadius = 2.2
        clip.shadowOffset = CGSize(width: 0, height: -1.5)

        container.addSublayer(paper)
        container.addSublayer(photo)
        container.addSublayer(clip)
        host.layer?.addSublayer(container)

        configure(image: image, from: from, to: to, tilt: tilt, pinned: pinned,
                  paperRadius: paperRadius, footerHeight: footerHeight, screen: screen)
    }

    private func configure(
        image: CGImage,
        from: CGRect,
        to: CGRect,
        tilt: CGFloat,
        pinned: Bool,
        paperRadius: CGFloat,
        footerHeight: CGFloat,
        screen: NSScreen
    ) {
        self.flightToken &+= 1
        self.isActive = true
        self.from = from
        self.to = to
        self.tilt = tilt
        self.paperRadius = paperRadius
        self.footerHeight = footerHeight
        self.falling = false
        self.duration = CaptureFlight.duration
        self.lastPathWidth = -1
        self.lastPathHeight = -1
        self.lastPathRadius = -1

        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: false)
            window.contentView?.frame = NSRect(origin: .zero, size: screen.frame.size)
        }
        window.alphaValue = 1
        let scale = screen.backingScaleFactor
        let dark = (NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = WashiPalette(dark: dark)
        let pinCG = WashiClothespinRenderer.cgImage(pinned: pinned, dark: dark, scale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.opacity = 1
        container.shadowColor = palette.flightShadowCG
        container.shadowOpacity = dark ? 0.42 : 0.22
        paper.backgroundColor = palette.flightPaperCG
        paper.borderColor = palette.flightBorderCG
        photo.contents = image
        clip.contents = pinCG
        clip.shadowColor = palette.flightShadowCG
        clip.shadowOpacity = dark ? 0.45 : 0.28
        for layer in [container, paper, photo, clip] as [CALayer] { layer.contentsScale = scale }
        CATransaction.commit()
    }

    private func run() {
        if falling { update(1); updateFall(0) } else { update(0) }
        window.orderFrontRegardless()
        start = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let k = min(1, (CACurrentMediaTime() - start) / duration)
        if falling { updateFall(k) } else { update(k) }
        guard k >= 1 else { return }
        timer?.invalidate()
        timer = nil
        completion()
        if falling {
            recycle()
            return
        }
        // The real card fades in underneath; this one fades out over it.
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { self.recycle() }
        })
    }

    private func updateFall(_ raw: Double) {
        let e = CGFloat(raw * raw * raw)
        let origin = window.frame.origin
        let angle = tilt + (tilt * 7 + 20) * e
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.position = CGPoint(x: to.midX - origin.x, y: to.maxY - origin.y - 520 * e)
        container.setAffineTransform(CGAffineTransform(rotationAngle: -angle * .pi / 180))
        container.opacity = Float(1 - e)
        CATransaction.commit()
    }

    private static func easeInOutCubic(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    private static func smooth(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    private func update(_ raw: Double) {
        let k = CGFloat(Self.easeInOutCubic(raw))
        let chrome = Float(Self.smooth(Double(k), 0.35, 1))
        let origin = window.frame.origin
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }

        let w = lerp(from.width, to.width), h = lerp(from.height, to.height)
        let topX = lerp(from.midX, to.midX) - origin.x
        let topY = lerp(from.maxY, to.maxY) - origin.y + sin(.pi * k) * Self.arc
        let inset = Frame.inset * k
        let footer = footerHeight * k
        let radius = lerp(0, paperRadius)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        container.position = CGPoint(x: topX, y: topY)
        // SwiftUI tilts clockwise for positive angles; Core Animation the other way.
        container.setAffineTransform(CGAffineTransform(rotationAngle: -tilt * .pi / 180 * k))
        if abs(w - lastPathWidth) > 0.25 || abs(h - lastPathHeight) > 0.25 || abs(radius - lastPathRadius) > 0.1 {
            lastPathWidth = w
            lastPathHeight = h
            lastPathRadius = radius
            container.shadowPath = CGPath(roundedRect: container.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }

        paper.frame = container.bounds
        paper.cornerRadius = radius
        paper.opacity = chrome
        photo.frame = CGRect(
            x: inset,
            y: inset + footer,
            width: max(0, w - inset * 2),
            height: max(0, h - inset * 2 - footer)
        )
        photo.cornerRadius = max(paperRadius > Frame.photoRadius ? 1.5 : 0.5, radius - inset)
        // The wooden clothespin grips the top edge: 28 points tall, 14 of them over the card.
        let pinSize = WashiClothespinRenderer.size
        clip.frame = CGRect(x: w / 2 - pinSize.width / 2, y: h - 14, width: pinSize.width, height: pinSize.height)
        clip.opacity = chrome
        CATransaction.commit()
    }
}
