import Foundation
import AVFoundation

/// Runs one libretro core on its own thread and plays its audio.
final class EmulatorSession {
    private let lock = NSLock()
    private var running = false
    private var paused = false
    private var speedValue = 1.0
    private var stopped = false
    private var actions: [() -> Void] = []
    private let finished = DispatchSemaphore(value: 0)
    private var engine: AVAudioEngine?
    private var scratch: UnsafeMutablePointer<Int16>?

    func start(system: ConsoleSystem, gamePath: String, saveName: String, completion: @escaping (String?) -> Void) {
        guard let corePath = system.corePath, FileManager.default.fileExists(atPath: corePath) else {
            completion("Il motore per \(system.name) non e' presente in questa versione dell'app.")
            finished.signal()
            return
        }
        let lib = Library.shared
        let biosPath = lib.biosDir.path
        let savesPath = lib.savesDir.path
        lock.lock(); running = true; lock.unlock()

        let t = Thread { [weak self] in
            guard let self = self else { return }
            lele_gl_install()
            let rc = lele_open(corePath, gamePath, biosPath, savesPath, saveName)
            if rc != 0 {
                var msg = String(cString: lele_last_error())
                if msg.isEmpty { msg = "Impossibile avviare il gioco." }
                if let hint = system.biosHint { msg += "\n\n" + hint }
                DispatchQueue.main.async { completion(msg) }
                self.finished.signal()
                return
            }
            DispatchQueue.main.async {
                self.startAudio()
                completion(nil)
            }
            while true {
                self.lock.lock()
                let go = self.running
                let isPaused = self.paused
                let speed = self.speedValue
                let pendingActions = self.actions
                self.actions.removeAll()
                self.lock.unlock()
                if !go { break }
                for a in pendingActions { a() }
                if isPaused { Thread.sleep(forTimeInterval: 0.02); continue }
                lele_run_frame(speed)
                if lele_shutdown_requested() != 0 { break }
            }
            lele_close()
            self.finished.signal()
        }
        t.name = "LeleRetro.Emulator"
        t.stackSize = 32 << 20
        t.qualityOfService = .userInteractive
        t.start()
    }

    private func startAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        let rate = lele_sample_rate()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        let cap = 16384
        let buf = UnsafeMutablePointer<Int16>.allocate(capacity: cap * 2)
        buf.initialize(repeating: 0, count: cap * 2)
        scratch = buf
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let total = Int(frameCount)
            let n = min(total, cap)
            _ = lele_audio_read(buf, UInt32(n))
            let list = UnsafeMutableAudioBufferListPointer(audioBufferList)
            if list.count >= 2,
               let l = list[0].mData?.assumingMemoryBound(to: Float.self),
               let r = list[1].mData?.assumingMemoryBound(to: Float.self) {
                for i in 0..<n {
                    l[i] = Float(buf[i * 2]) / 32768.0
                    r[i] = Float(buf[i * 2 + 1]) / 32768.0
                }
                if total > n { for i in n..<total { l[i] = 0; r[i] = 0 } }
            }
            return noErr
        }
        let eng = AVAudioEngine()
        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: format)
        do { try eng.start() } catch { return }
        engine = eng
    }

    func setPaused(_ value: Bool) {
        lock.lock(); paused = value; lock.unlock()
        if value { engine?.pause() } else { try? engine?.start() }
        if value { perform { lele_flush_sram() } }
    }

    func setSpeed(_ value: Double) {
        lock.lock(); speedValue = value; lock.unlock()
    }

    func perform(_ block: @escaping () -> Void) {
        lock.lock(); actions.append(block); lock.unlock()
    }

    func saveState(path: String, completion: @escaping (Bool) -> Void) {
        perform {
            let ok = lele_save_state(path) != 0
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func loadState(path: String, completion: @escaping (Bool) -> Void) {
        perform {
            let ok = lele_load_state(path) != 0
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func stop() {
        lock.lock()
        if stopped { lock.unlock(); return }
        stopped = true
        running = false
        lock.unlock()
        engine?.stop()
        engine = nil
        _ = finished.wait(timeout: .now() + 5)
        scratch?.deallocate()
        scratch = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
