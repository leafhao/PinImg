import AppKit
import Vision

struct Line: Codable {
  let text: String
  let box: CGRect
  func rect(in size: CGSize) -> CGRect {
    CGRect(
      x: box.minX * size.width, y: box.minY * size.height, width: box.width * size.width,
      height: box.height * size.height)
  }
}

// This mode runs before NSApplication starts. Only the parent owns the pasteboard.
func runOCRWorker() throws {
  let input = FileHandle.standardInput.readDataToEndOfFile()
  guard let image = decode(input, maxSide: 4800) else { throw CocoaError(.fileReadCorruptFile) }
  let request = VNRecognizeTextRequest()
  request.recognitionLevel = .accurate
  request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
  request.usesLanguageCorrection = false
  try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
  let lines = [Line](
    (request.results ?? []).compactMap { result in
      guard let text = result.topCandidates(1).first?.string else { return nil }
      return Line(text: text, box: result.boundingBox)
    })
  try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(lines))
}

// A single worker bounds model memory. A cancelled or closed pin receives no result.
@MainActor final class Reader {
  private var process: Process?
  weak var owner: Pin?
  func cancel() {
    let old = owner
    owner = nil
    if let process, process.isRunning { process.terminate() }
    process = nil
    old?.setReading(false)
  }
  func start(_ pin: Pin, data: Data) {
    cancel()
    let child = Process()
    let input = Pipe()
    let output = Pipe()
    child.executableURL = Bundle.main.executableURL
    child.arguments = ["--ocr-worker"]
    child.standardInput = input
    child.standardOutput = output
    do { try child.run() } catch {
      Hub.shared.toast("无法启动文字识别")
      return
    }
    process = child
    owner = pin
    pin.setReading(true)
    DispatchQueue.global(qos: .userInitiated).async { [weak self, weak pin] in
      let writer = input.fileHandleForWriting
      try? writer.write(contentsOf: data)
      try? writer.close()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      child.waitUntilExit()
      let result = try? JSONDecoder().decode([Line].self, from: data)
      DispatchQueue.main.async { [weak self, weak pin] in
        guard let self, self.process === child else { return }
        self.process = nil
        self.owner = nil
        guard let pin else { return }
        pin.setReading(false)
        guard let lines = result else {
          Hub.shared.toast("文字识别失败，请重试")
          return
        }
        guard !lines.isEmpty else {
          Hub.shared.toast("未检测到文字")
          return
        }
        pin.showLines(lines)
      }
    }
  }
}
