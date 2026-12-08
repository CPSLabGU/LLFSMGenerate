import ArgumentParser
import Foundation
@testable import GeneratorCommands
import TestHelpers
import Testing
import VHDLKripkeStructures

/// Tests for ``StructureCommand``.
@Suite
final class StructureCommandTests: MachineTester {

    /// The generated Kripke structure file.
    var output: URL {
        self.arrangement1Folder.appendingPathComponent("output.json", isDirectory: false)
    }

    /// Replace the fixture's partial structure with a complete one-node graph for command tests.
    func installSelfLoopStructure() throws {
        guard let initialNode = KripkeStructure.pingPongStructure.initialStates.first else {
            Issue.record("The ping-pong fixture has no initial node.")
            return
        }
        let structure = KripkeStructure(
            nodes: [initialNode],
            edges: [initialNode: [Edge(target: initialNode, cost: .zero)]],
            initialStates: [initialNode]
        )
        try self.encoder.encode(structure).write(to: self.pingMachineKripkeStructure)
    }

    /// Test the command configuration and paths derived from its arrangement argument.
    @Test
    func testCommandConfigurationAndPaths() throws {
        let command = try StructureCommand.parse([self.arrangement1Folder.path])
        #expect(StructureCommand.configuration.commandName == "structure")
        #expect(command.url == self.arrangement1Folder)
        #expect(command.model == self.arrangement1Folder.appendingPathComponent("model.json"))
        #expect(command.output == self.output)
        #expect(command.engine == .default)
    }

    /// Test that an explicit engine argument is parsed.
    @Test
    func testEngineArgumentParsing() throws {
        let command = try StructureCommand.parse([self.arrangement1Folder.path, "--engine", "CPU"])
        #expect(command.engine == .CPU)
    }

    /// Test that running the command writes a decodable Kripke structure.
    @Test
    func testRunGeneratesKripkeStructure() async throws {
        try self.installSelfLoopStructure()
        let command = try StructureCommand.parse([self.arrangement1Folder.path])
        try await command.run()
        var isDirectory: ObjCBool = false
        #expect(self.manager.fileExists(atPath: self.output.path, isDirectory: &isDirectory))
        #expect(!isDirectory.boolValue)
        let structure = try self.decoder.decode(KripkeStructure.self, from: Data(contentsOf: self.output))
        #expect(!structure.nodes.isEmpty)
        #expect(!structure.edges.isEmpty)
    }

    /// Test that successful generation replaces an existing output file.
    @Test
    func testRunOverwritesExistingOutput() async throws {
        try self.installSelfLoopStructure()
        #expect(self.manager.createFile(atPath: self.output.path, contents: Data("stale".utf8)))
        let command = try StructureCommand.parse([self.arrangement1Folder.path])
        try await command.run()
        let structure = try self.decoder.decode(KripkeStructure.self, from: Data(contentsOf: self.output))
        #expect(!structure.nodes.isEmpty)
        #expect(!structure.edges.isEmpty)
    }

    /// Test that an invalid model is rejected before output is written.
    @Test
    func testRunThrowsForInvalidModel() async throws {
        try Data("not json".utf8)
            .write(
                to: self.arrangement1Folder.appendingPathComponent("model.json", isDirectory: false)
            )
        let command = try StructureCommand.parse([self.arrangement1Folder.path])
        await #expect(throws: DecodingError.self) {
            try await command.run()
        }
        #expect(!self.manager.fileExists(atPath: self.output.path))
    }

    /// Test that a missing machine structure is reported and leaves existing output intact.
    @Test
    func testRunThrowsForMissingDependencyStructure() async throws {
        let previousOutput = Data("existing output".utf8)
        #expect(self.manager.createFile(atPath: self.output.path, contents: previousOutput))
        try self.manager.removeItem(at: self.pingMachineKripkeStructure)
        let command = try StructureCommand.parse([self.arrangement1Folder.path])
        let error = await #expect(throws: GenerationError.self) {
            try await command.run()
        }
        #expect(
            error
                == .invalidDependency(message: "The PingMachine_inst instance is missing a Kripke structure")
        )
        #expect(try Data(contentsOf: self.output) == previousOutput)
    }

}
