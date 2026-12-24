import ActivityKit
import Foundation
import Testing
@testable import LocalPlaud

@MainActor struct ProgressActivityTests {
    @Test func appearsOnlyWhileSomethingRuns() {
        #expect(ProgressActivity.appears(.running, mayAppear: true))
        // After a start of the app, nothing may claim to load before bytes have come in.
        #expect(!ProgressActivity.appears(.running, mayAppear: false))
        for phase in [ProgressAttributes.Phase.paused, .preparing, .done, .failed] { #expect(!ProgressActivity.appears(phase, mayAppear: true)) }
    }

    @Test func knowsWhenEverythingHasArrived() throws {
        let model = SpeechModel.redux, files = FileManager.default, folder = model.folder
        try #require(!files.fileExists(atPath: folder.path), "A real model is here, so this test leaves it alone.")
        defer { try? files.removeItem(at: folder) }
        #expect(!ModelDownloads.isComplete(model))
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = "SpeechModels/\(model.rawValue)/part.bin", file = ModelFile(url: URL(string: "https://example.com/part.bin")!, path: path, size: 4)
        try JSONEncoder().encode([file]).write(to: folder.appending(path: "files.json"))
        #expect(!ModelDownloads.isComplete(model))
        try Data([1, 2]).write(to: file.place)
        #expect(!ModelDownloads.isComplete(model))
        try Data([1, 2, 3, 4]).write(to: file.place)
        #expect(ModelDownloads.isComplete(model))
    }
}
