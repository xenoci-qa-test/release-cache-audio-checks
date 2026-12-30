import AVFoundation
import XCTest
@testable import AudioChecks

final class AudioTests: XCTestCase, AVAudioPlayerDelegate, AVAudioRecorderDelegate {
    private var finished: XCTestExpectation?
    private var succeeded = false

    override func setUp() {
        continueAfterFailure = false
    }

    private func temporaryFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + name)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        succeeded = flag
        finished?.fulfill()
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        succeeded = flag
        finished?.fulfill()
    }

    func testRecordingWithStubbedInput() throws {
        let url = temporaryFile("stub.caf")
        let input = ToneInput()
        let recorder = Recorder(input: input)
        try recorder.start(writingTo: url, format: input.format)
        recorder.stop()
        XCTAssertNil(recorder.failure)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.length, 22_050)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        XCTAssertGreaterThan(level(buffer), 0.3)
    }

    func testPlayback() throws {
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        print("SIM_ROUTE outputs=\(AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue })")
        let url = temporaryFile("play.caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        var file: AVAudioFile? = try AVAudioFile(forWriting: url, settings: format.settings)
        try file?.write(from: tone(seconds: 1, format: format))
        file = nil
        let player = try AVAudioPlayer(contentsOf: url)
        player.delegate = self
        finished = expectation(description: "played to the end")
        XCTAssertTrue(player.play())
        wait(for: [finished!], timeout: 60)
        XCTAssertTrue(succeeded)
    }

    func testEngineOutput() throws {
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        let heard = expectation(description: "mixer produced sound")
        heard.assertForOverFulfill = false
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            if level(buffer) > 0.05 { heard.fulfill() }
        }
        try engine.start()
        let played = expectation(description: "buffer played back")
        node.scheduleBuffer(try tone(seconds: 1, format: format), completionCallbackType: .dataPlayedBack) { _ in played.fulfill() }
        node.play()
        wait(for: [heard, played], timeout: 60)
        engine.stop()
    }

    func testOfflineRendering() throws {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        try engine.start()
        node.scheduleBuffer(try tone(seconds: 1, format: format), completionHandler: nil)
        node.play()
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
        XCTAssertEqual(try engine.renderOffline(4096, to: buffer), .success)
        XCTAssertGreaterThan(level(buffer), 0.1)
        engine.stop()
    }

    func testMicrophoneRecording() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord)
        try session.setActive(true)
        print("SIM_INPUT available=\(session.isInputAvailable) permission=\(AVAudioApplication.shared.recordPermission.rawValue) inputs=\((session.availableInputs ?? []).map { $0.portType.rawValue })")
        let url = temporaryFile("microphone.caf")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        finished = expectation(description: "recorded to the end")
        XCTAssertTrue(recorder.record(forDuration: 1))
        wait(for: [finished!], timeout: 60)
        XCTAssertTrue(succeeded)
        let file = try AVAudioFile(forReading: url)
        XCTAssertGreaterThan(file.length, 20_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        print("SIM_RECORDED frames=\(file.length) level=\(level(buffer))")
    }
}
