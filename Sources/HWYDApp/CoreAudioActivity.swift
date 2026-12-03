import Combine
import CoreAudio
import Darwin
import Foundation
import HWYDCore

/// Which other applications read the microphone or play audio, from Core Audio's process objects.
/// Never opens a device. Core Audio reports a process that starts or stops audio altogether
/// (`kAudioProcessPropertyIsRunning`) and nothing when it releases the microphone while it keeps
/// playing: `kAudioProcessPropertyIsRunningInput` and `IsRunningOutput` have no notification
/// (measured with a probe, November 2026). Hence the reading every two seconds while a conversation
/// is followed, every ten seconds while an application only plays, and none otherwise. The HAL is
/// read on a queue of its own, never on the main thread.
@MainActor final class CoreAudioActivity: AudioActivity {
    private let subject = PassthroughSubject<[AppAudioActivity], Never>()
    private let reader = Reader()
    private var attention = AudioAttention.off

    var readings: AnyPublisher<[AppAudioActivity], Never> { subject.eraseToAnyPublisher() }
    func attend(_ attention: AudioAttention) {
        guard attention != self.attention else { return }
        self.attention = attention
        reader.attend(attention) { [weak self] reading in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.subject.send(reading) } }
        }
    }

    /// Its state is only touched on its queue.
    private final class Reader: @unchecked Sendable {
        private let queue = DispatchQueue(label: "dev.lepee.hwyd.audio-activity", qos: .utility)
        private var attention = AudioAttention.off
        private var deliver: (@Sendable ([AppAudioActivity]) -> Void)?
        private var list: DeviceWatch?
        private var processes: [AudioObjectID: DeviceWatch] = [:]
        /// The application of each process object; nil for our own process and for one outside any application.
        private var apps: [AudioObjectID: ConversationApp?] = [:]
        private var pending: DispatchWorkItem?
        private var timer: DispatchSourceTimer?
        private var last: [AppAudioActivity]?

        func attend(_ attention: AudioAttention, deliver: @escaping @Sendable ([AppAudioActivity]) -> Void) {
            queue.async { [self] in
                let was = self.attention
                self.attention = attention; self.deliver = deliver
                timer?.cancel(); timer = nil
                guard attention != .off else { stop(); return }
                if let every = attention.interval {
                    let timer = DispatchSource.makeTimerSource(queue: queue)
                    timer.schedule(deadline: .now() + .seconds(every), repeating: .seconds(every), leeway: .milliseconds(every * 250))
                    timer.setEventHandler { [weak self] in self?.read() }
                    timer.resume()
                    self.timer = timer
                }
                guard was == .off else { return }
                list = DeviceWatch(listeners: [(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList))], queue: queue) { [weak self] in self?.changed() }
                read()
            }
        }
        private func stop() {
            pending?.cancel(); pending = nil
            list?.cancel(); list = nil
            processes.values.forEach { $0.cancel() }
            processes = [:]; apps = [:]; last = nil
        }
        /// A process that opens the microphone notifies several times within a few milliseconds.
        private func changed() {
            pending?.cancel()
            let read = DispatchWorkItem { [weak self] in self?.read() }
            pending = read
            queue.asyncAfter(deadline: .now() + .milliseconds(250), execute: read)
        }
        private func read() {
            guard attention != .off else { return }
            let current = HAL.processObjects()
            for gone in Set(processes.keys).subtracting(current) {
                processes.removeValue(forKey: gone)?.cancel()
                apps.removeValue(forKey: gone)
            }
            for object in current where processes[object] == nil {
                processes[object] = DeviceWatch(listeners: [(object, HAL.address(kAudioProcessPropertyIsRunning))], queue: queue) { [weak self] in self?.changed() }
            }
            let reading = current.compactMap { object -> AppAudioActivity? in
                let input = HAL.flag(object, kAudioProcessPropertyIsRunningInput), output = HAL.flag(object, kAudioProcessPropertyIsRunningOutput)
                guard input || output, let app = app(of: object) else { return nil }
                return AppAudioActivity(app: app, readsMicrophone: input, playsAudio: output)
            }
            guard attention == .closely || reading != last else { return }
            last = reading
            deliver?(reading)
        }
        private func app(of object: AudioObjectID) -> ConversationApp? {
            if let known = apps[object] { return known }
            let app = (try? HAL.scalar(object, kAudioProcessPropertyPID, as: pid_t.self)).flatMap { $0 == getpid() ? nil : Self.app(of: $0) }
            apps[object] = .some(app)
            return app
        }
        /// The process the system holds responsible for a service: Safari for the WebKit service
        /// that reads the microphone for it. Not a public symbol, hence looked up and optional.
        private static let responsible = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
            .map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }
        private static func executable(of pid: pid_t) -> String? {
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
        }
        private static func app(of pid: pid_t) -> ConversationApp? {
            guard var executable = executable(of: pid) else { return nil }
            if ConversationApp.bundlePath(ofExecutable: executable) == nil, ConversationApp.isService(executable: executable),
               let owner = responsible?(pid), owner > 0, owner != getpid(), let path = Self.executable(of: owner) { executable = path }
            guard let path = ConversationApp.bundlePath(ofExecutable: executable), let bundle = Bundle(path: path) else { return nil }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            return ConversationApp(id: bundle.bundleIdentifier ?? path, name: name)
        }
    }
}
