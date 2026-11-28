import UIKit
import SwiftUI

// MARK: - On-screen controller

final class ControlsView: UIView {
    var showTriggers = false { didSet { setNeedsLayout() } }

    private struct Btn {
        var id: Int
        var title: String
        var rect: CGRect
        var round: Bool
    }

    private var buttons: [Btn] = []
    private var dpadCenter = CGPoint.zero
    private var dpadRadius: CGFloat = 72
    private var pressedMask: UInt32 = 0
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        let s = safeAreaInsets
        let landscape = w > h
        buttons.removeAll()

        var dc: CGPoint, fc: CGPoint
        if landscape {
            dc = CGPoint(x: s.left + 125, y: h - s.bottom - 110)
            fc = CGPoint(x: w - s.right - 125, y: h - s.bottom - 110)
        } else {
            let x = max(105, w * 0.27)
            dc = CGPoint(x: x, y: h - s.bottom - 150)
            fc = CGPoint(x: w - x, y: h - s.bottom - 150)
        }
        dpadCenter = dc
        dpadRadius = 72

        let d: CGFloat = 50, r: CGFloat = 30
        func face(_ id: Int, _ title: String, _ dx: CGFloat, _ dy: CGFloat) {
            buttons.append(Btn(id: id, title: title, rect: CGRect(x: fc.x + dx - r, y: fc.y + dy - r, width: r * 2, height: r * 2), round: true))
        }
        face(8, "A", d, 0)
        face(0, "B", 0, d)
        face(9, "X", 0, -d)
        face(1, "Y", -d, 0)

        func pill(_ id: Int, _ title: String, _ c: CGPoint, _ pw: CGFloat = 80, _ ph: CGFloat = 36) {
            buttons.append(Btn(id: id, title: title, rect: CGRect(x: c.x - pw / 2, y: c.y - ph / 2, width: pw, height: ph), round: false))
        }
        let ly: CGFloat
        let lx: CGFloat, rx: CGFloat
        if landscape {
            ly = s.top + 36
            lx = s.left + 90; rx = w - s.right - 90
        } else {
            ly = dc.y - dpadRadius - 62
            lx = dc.x; rx = fc.x
        }
        pill(10, "L", CGPoint(x: lx, y: ly), 96, 40)
        pill(11, "R", CGPoint(x: rx, y: ly), 96, 40)
        if showTriggers {
            pill(12, "L2", CGPoint(x: lx, y: ly - 48), 96, 36)
            pill(13, "R2", CGPoint(x: rx, y: ly - 48), 96, 36)
        }
        let by = h - s.bottom - (landscape ? 30 : 36)
        pill(2, "SELECT", CGPoint(x: w / 2 - 52, y: by), 88, 32)
        pill(3, "START", CGPoint(x: w / 2 + 52, y: by), 88, 32)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let on = UIColor(white: 1, alpha: 0.55)
        let off = UIColor(white: 1, alpha: 0.2)
        let c = dpadCenter, dp = dpadRadius
        let t = dp * 0.66
        func fill(_ r: CGRect, _ pressed: Bool, _ radius: CGFloat) {
            (pressed ? on : off).setFill()
            UIBezierPath(roundedRect: r, cornerRadius: radius).fill()
        }
        fill(CGRect(x: c.x - t / 2, y: c.y - t / 2, width: t, height: t), false, 6)
        fill(CGRect(x: c.x - t / 2, y: c.y - dp, width: t, height: dp - t / 2 + 4), pressedMask & (1 << 4) != 0, 10)
        fill(CGRect(x: c.x - t / 2, y: c.y + t / 2 - 4, width: t, height: dp - t / 2 + 4), pressedMask & (1 << 5) != 0, 10)
        fill(CGRect(x: c.x - dp, y: c.y - t / 2, width: dp - t / 2 + 4, height: t), pressedMask & (1 << 6) != 0, 10)
        fill(CGRect(x: c.x + t / 2 - 4, y: c.y - t / 2, width: dp - t / 2 + 4, height: t), pressedMask & (1 << 7) != 0, 10)

        for b in buttons {
            let pressed = pressedMask & (1 << UInt32(b.id)) != 0
            (pressed ? on : off).setFill()
            if b.round { UIBezierPath(ovalIn: b.rect).fill() }
            else { UIBezierPath(roundedRect: b.rect, cornerRadius: b.rect.height / 2).fill() }
            let font = UIFont.systemFont(ofSize: b.round ? 20 : 13, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(white: 1, alpha: 0.92)]
            let size = (b.title as NSString).size(withAttributes: attrs)
            (b.title as NSString).draw(at: CGPoint(x: b.rect.midX - size.width / 2, y: b.rect.midY - size.height / 2), withAttributes: attrs)
        }
    }

    private func maskAt(_ p: CGPoint) -> UInt32 {
        var m: UInt32 = 0
        let dx = p.x - dpadCenter.x, dy = p.y - dpadCenter.y
        if hypot(dx, dy) <= dpadRadius * 1.45 {
            let dead = dpadRadius * 0.26
            if dx < -dead { m |= 1 << 6 } else if dx > dead { m |= 1 << 7 }
            if dy < -dead { m |= 1 << 4 } else if dy > dead { m |= 1 << 5 }
        }
        for b in buttons where b.rect.insetBy(dx: -8, dy: -8).contains(p) {
            m |= 1 << UInt32(b.id)
        }
        return m
    }

    private func update(_ event: UIEvent?) {
        var m: UInt32 = 0
        if let all = event?.allTouches {
            for t in all where t.phase != .ended && t.phase != .cancelled {
                m |= maskAt(t.location(in: self))
            }
        }
        if m != pressedMask {
            if m & ~pressedMask != 0 { haptic.impactOccurred() }
            pressedMask = m
            lele_set_input(m)
            setNeedsDisplay()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { update(event) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { update(event) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { update(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { update(event) }
}

// MARK: - Game screen

final class PlayerViewController: UIViewController {
    private let game: Game
    private let onClose: () -> Void
    private let session = EmulatorSession()
    private let screenLayer = CALayer()
    private let controls = ControlsView()
    private let menuButton = UIButton(type: .system)
    private let infoLabel = UILabel()
    private var link: CADisplayLink?
    private var pixels: UnsafeMutablePointer<UInt32>?
    private var pixelCap: UInt32 = 0
    private var aspect: CGFloat = 4.0 / 3.0
    private var fast = false
    private var closed = false
    private var toastToken = 0

    init(game: Game, onClose: @escaping () -> Void) {
        self.game = game
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        UIApplication.shared.isIdleTimerDisabled = true

        screenLayer.backgroundColor = UIColor.black.cgColor
        screenLayer.magnificationFilter = .linear
        screenLayer.minificationFilter = .linear
        view.layer.addSublayer(screenLayer)

        controls.frame = view.bounds
        controls.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controls.showTriggers = game.system.hasTriggers
        view.addSubview(controls)

        menuButton.setImage(UIImage(systemName: "line.3.horizontal.circle.fill"), for: .normal)
        menuButton.tintColor = UIColor(white: 1, alpha: 0.7)
        menuButton.addTarget(self, action: #selector(showMenu), for: .touchUpInside)
        view.addSubview(menuButton)

        infoLabel.textColor = .white
        infoLabel.textAlignment = .center
        infoLabel.numberOfLines = 0
        infoLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        infoLabel.text = "Caricamento di \(game.title)…"
        view.addSubview(infoLabel)

        guard let path = game.launchPath else { fail("Non trovo il file del gioco."); return }
        session.start(system: game.system, gamePath: path, saveName: Library.shared.saveName(for: game)) { [weak self] err in
            guard let self = self, !self.closed else { return }
            if let err = err { self.fail(err); return }
            self.infoLabel.isHidden = true
            self.startLink()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds
        let s = view.safeAreaInsets
        var r: CGRect
        if b.width > b.height {
            let availW = b.width - s.left - s.right - 280
            var h = b.height - 16
            var w = h * aspect
            if w > availW { w = max(availW, b.width * 0.4); h = w / aspect }
            r = CGRect(x: (b.width - w) / 2, y: (b.height - h) / 2, width: w, height: h)
        } else {
            let w = b.width
            let h = w / aspect
            r = CGRect(x: 0, y: s.top + 6, width: w, height: h)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screenLayer.frame = r
        CATransaction.commit()
        menuButton.frame = CGRect(x: b.width - s.right - 54, y: s.top + 6, width: 44, height: 44)
        infoLabel.frame = CGRect(x: 24, y: b.height / 2 - 60, width: b.width - 48, height: 120)
        view.bringSubviewToFront(menuButton)
    }

    private func startLink() {
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        let cap = lele_max_pixels()
        if pixels == nil || cap > pixelCap {
            pixels?.deallocate()
            pixels = UnsafeMutablePointer<UInt32>.allocate(capacity: Int(cap))
            pixelCap = cap
        }
        guard let px = pixels else { return }
        var w: UInt32 = 0, h: UInt32 = 0
        let a = CGFloat(lele_aspect())
        if abs(a - aspect) > 0.001 && a > 0.2 && a < 5 { aspect = a; view.setNeedsLayout() }
        if lele_copy_frame(px, cap, &w, &h) == 0 || w == 0 || h == 0 { return }
        let data = Data(bytes: px, count: Int(w) * Int(h) * 4)
        guard let provider = CGDataProvider(data: data as CFData) else { return }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let img = CGImage(width: Int(w), height: Int(h), bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: Int(w) * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info,
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screenLayer.contents = img
        CATransaction.commit()
    }

    private func toast(_ text: String) {
        toastToken += 1
        let token = toastToken
        infoLabel.text = text
        infoLabel.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self = self, self.toastToken == token else { return }
            self.infoLabel.isHidden = true
        }
    }

    private func fail(_ message: String) {
        let ac = UIAlertController(title: "Non riesco ad avviare il gioco", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.close() })
        present(ac, animated: true)
    }

    @objc private func showMenu() {
        session.setPaused(true)
        lele_set_input(0)
        let ac = UIAlertController(title: game.title, message: nil, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "Riprendi", style: .default) { [weak self] _ in self?.session.setPaused(false) })
        ac.addAction(UIAlertAction(title: "Salva stato", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.session.setPaused(false)
            self.session.saveState(path: Library.shared.statePath(for: self.game)) { ok in
                self.toast(ok ? "Stato salvato" : "Questo gioco non supporta gli stati")
            }
        })
        ac.addAction(UIAlertAction(title: "Carica stato", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let p = Library.shared.statePath(for: self.game)
            self.session.setPaused(false)
            if !FileManager.default.fileExists(atPath: p) { self.toast("Nessuno stato salvato"); return }
            self.session.loadState(path: p) { ok in self.toast(ok ? "Stato caricato" : "Impossibile caricare lo stato") }
        })
        ac.addAction(UIAlertAction(title: fast ? "Velocita' normale" : "Avanti veloce (x2)", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.fast.toggle()
            self.session.setSpeed(self.fast ? 2.0 : 1.0)
            self.session.setPaused(false)
        })
        ac.addAction(UIAlertAction(title: "Esci dal gioco", style: .destructive) { [weak self] _ in self?.close() })
        present(ac, animated: true)
    }

    private func close() {
        if closed { return }
        closed = true
        link?.invalidate()
        link = nil
        lele_set_input(0)
        session.stop()
        pixels?.deallocate()
        pixels = nil
        UIApplication.shared.isIdleTimerDisabled = false
        onClose()
    }

    deinit {
        link?.invalidate()
        if !closed { session.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        pixels?.deallocate()
    }
}

struct PlayerContainer: UIViewControllerRepresentable {
    let game: Game
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> PlayerViewController {
        PlayerViewController(game: game, onClose: onClose)
    }

    func updateUIViewController(_ vc: PlayerViewController, context: Context) {}
}
