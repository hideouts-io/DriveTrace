import Foundation
import Testing
@testable import DriveCore
@testable import DriveTrace

/// Real startup failures before credential restoration; no Keychain or Google operation is reached.
@Suite @MainActor struct StartupRecoveryTests {
    @Test func startupFailureKeepsSignInConnectorAvailable() async throws {
        let fixture = try startupObstruction()
        defer { removeStartupFixture(fixture.directory) }
        let model = AppModel(previewStore: PreviewStore(root: fixture.previewRoot))

        await model.start()

        #expect(model.ready && !model.busy)
        #expect(model.error?.contains("non-directory or symbolic link") == true)
        #expect(model.client != nil)
        #expect(!model.connected && model.database == nil)
        #expect(try Data(contentsOf: fixture.previewRoot) == fixture.contents)

        let startupError = model.error
        await model.start()
        #expect(model.error == startupError)
        #expect(model.client != nil)
        #expect(model.database == nil)
        #expect(try Data(contentsOf: fixture.previewRoot) == fixture.contents)
    }

    @Test func startupFailurePreservesRetainedWorkspaceAndCachedRows() async throws {
        let fixture = try startupObstruction()
        defer { removeStartupFixture(fixture.directory) }
        let path = fixture.directory.appendingPathComponent("drive.sqlite").path
        var database = try Database(path: path)
        var databaseOpen = true
        let retained = DriveFile(id: "retained-file", name: "Retained file", mimeType: "text/plain")
        let rootID = "retained-account-root"
        let lastSync = "2026-12-01T00:00:00Z"
        let model = AppModel(previewStore: PreviewStore(root: fixture.previewRoot))
        do {
            try await database.beginBaseline(stream: "user")
            try await database.stage([retained], stream: "user")
            try await database.promote(stream: "user", cursor: "retained-cursor", detected: lastSync)
            try await database.setSetting("rootID", value: rootID)
            try await database.setSetting("lastSync", value: lastSync)
            model.database = database
            model.files = [retained]; model.results = [retained]
            model.rootID = rootID; model.selectedFile = retained.id

            await model.start()

            #expect(model.ready && !model.busy)
            #expect(model.error?.contains("non-directory or symbolic link") == true)
            #expect(model.client != nil)
            #expect(model.database === database)
            #expect(model.files == [retained] && model.results == [retained])
            #expect(model.rootID == rootID && model.selectedFile == retained.id)
            #expect(try Data(contentsOf: fixture.previewRoot) == fixture.contents)
            #expect(try await database.files() == [retained])
            #expect(try await database.cursor("user") == "retained-cursor")
            #expect(try await database.setting("rootID") == rootID)
            #expect(try await database.setting("lastSync") == lastSync)

            try await database.close(); databaseOpen = false
            database = try Database(path: path); databaseOpen = true
            #expect(try await database.files() == [retained])
            #expect(try await database.cursor("user") == "retained-cursor")
            #expect(try await database.setting("rootID") == rootID)
            #expect(try await database.setting("lastSync") == lastSync)
            try await database.close(); databaseOpen = false
        } catch {
            if databaseOpen {
                do { try await database.close() }
                catch { Issue.record(error) }
            }
            throw error
        }
    }
}

private func startupObstruction() throws -> (directory: URL, previewRoot: URL, contents: Data) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("drivetrace-startup-recovery-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let previewRoot = directory.appendingPathComponent("previews")
    let contents = Data("Retained startup obstruction".utf8)
    do { try contents.write(to: previewRoot, options: .withoutOverwriting) }
    catch {
        do { try FileManager.default.removeItem(at: directory) }
        catch { Issue.record(error) }
        throw error
    }
    return (directory, previewRoot, contents)
}

private func removeStartupFixture(_ directory: URL) {
    do { try FileManager.default.removeItem(at: directory) }
    catch { Issue.record(error) }
}
