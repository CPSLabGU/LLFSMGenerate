import ArgumentParser
import Foundation
@testable import GeneratorCommands
import JavascriptModel
import TestHelpers
import Testing
import VHDLKripkeStructureStorage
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

    /// Create a nested arrangement fixture for dependency-loading tests.
    func createNestedArrangement(at url: URL) throws {
        try self.manager.createDirectory(at: url, withIntermediateDirectories: true)
        let model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        let modelData = try self.encoder.encode(model)
        try modelData.write(to: url.appendingPathComponent("model.json", isDirectory: false))
        let structureData = try self.encoder.encode(KripkeStructure.pingPongStructure)
        try structureData.write(to: url.appendingPathComponent("output.json", isDirectory: false))
    }

    /// Create an arrangement model that references the provided nested arrangement paths.
    func modelReferencingArrangements(_ references: [ArrangementReference]) -> ArrangementModel {
        var model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        model.machines = []
        model.arrangements = references
        return model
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

    /// Test that machine structures are loaded from model references.
    @Test
    func testMachineKripkeStructuresAreLoaded() throws {
        let model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        let structures = try model.kripkeStructures
        #expect(structures.count == 1)
        #expect(structures.values.contains(KripkeStructure.pingPongStructure))
    }

    @Test(arguments: [StoreType.inMemory, .sqlite])
    func testStoresLoadDistinctAndRepeatedTypes(storeType: StoreType) async throws {
        try self.manager.createDirectory(at: self.buildFolder, withIntermediateDirectories: true)
        let nestedPath = self.machineScope.appendingPathComponent("Nested.arrangement", isDirectory: true)
        try self.manager.createDirectory(at: nestedPath, withIntermediateDirectories: true)
        let seed = InMemoryStore()
        try await seed.load(structure: KripkeStructure.pingPongStructure)
        try await seed.writeJSONLines(to: nestedPath.appendingPathComponent("output.stream"))

        var model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        var repeatedMachine = model.machines[0]
        repeatedMachine.name = "AnotherPing_inst"
        model.machines.append(repeatedMachine)
        model.arrangements = [ArrangementReference(name: "Nested_inst", path: nestedPath.path, mappings: [])]

        let stores = try await model.stores(buildFolder: self.buildFolder, storeType: storeType)
        #expect(stores.count == 3)
        for store in stores.values {
            #expect(try await store.nodeCount == KripkeStructure.pingPongStructure.nodes.count)
        }
        let machineStores = stores.filter { $0.key.type.rawValue == "PingMachine" }.map(\.value)
        #expect(machineStores.count == 2)
        if machineStores.count == 2 {
            #expect(machineStores[0] as AnyObject === machineStores[1] as AnyObject)
        }
    }

    /// Test that a model without dependencies returns an empty structure dictionary.
    @Test
    func testKripkeStructuresAreEmptyWithoutDependencies() throws {
        var model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        model.machines = []
        #expect(try model.kripkeStructures.isEmpty)
    }

    /// Test that duplicate machine references are rejected.
    @Test
    func testDuplicateMachineReferencesThrow() throws {
        var model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        model.machines.append(model.machines[0])
        let error = #expect(throws: GenerationError.self) {
            try model.kripkeStructures
        }
        #expect(error == .invalidDependency(message: "Duplicate machine instances found."))
    }

    /// Test that an invalid machine instance name is rejected.
    @Test
    func testInvalidMachineInstanceNameThrows() throws {
        var model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        model.machines[0].name = "invalid name"
        let error = #expect(throws: GenerationError.self) {
            try model.kripkeStructures
        }
        #expect(error == .invalidFormat(message: "The invalid name instance has an invalid format"))
    }

    /// Test that an invalid machine type name is rejected.
    @Test
    func testInvalidMachineTypeNameThrows() throws {
        let machinePath = self.machineScope.appendingPathComponent("invalid name.machine", isDirectory: true)
        try self.manager.createDirectory(at: machinePath, withIntermediateDirectories: true)
        try self.encoder.encode(KripkeStructure.pingPongStructure)
            .write(to: machinePath.appendingPathComponent("output.json", isDirectory: false))
        var model = ArrangementModel.pingArrangement(path: self.pingMachineFolder)
        model.machines[0].path = machinePath.path
        let error = #expect(throws: GenerationError.self) {
            try model.kripkeStructures
        }
        #expect(error == .invalidFormat(message: "The PingMachine_inst instance has an invalid format"))
    }

    /// Test that nested arrangement structures and their machine dependencies are loaded recursively.
    @Test
    func testNestedArrangementDependenciesAreLoaded() throws {
        let nestedPath = self.machineScope.appendingPathComponent("Nested.arrangement", isDirectory: true)
        try self.createNestedArrangement(at: nestedPath)
        let reference = ArrangementReference(name: "Nested_inst", path: nestedPath.path, mappings: [])
        let model = self.modelReferencingArrangements([reference])
        let structures = try model.kripkeStructures
        #expect(structures.count == 2)
    }

    /// Test that recursive loading rejects dependencies duplicated by separate sub-arrangements.
    @Test
    func testDuplicateNestedDependenciesThrow() throws {
        let nestedPath = self.machineScope.appendingPathComponent("Nested.arrangement", isDirectory: true)
        try self.createNestedArrangement(at: nestedPath)
        let first = ArrangementReference(name: "First_inst", path: nestedPath.path, mappings: [])
        let second = ArrangementReference(name: "Second_inst", path: nestedPath.path, mappings: [])
        let model = self.modelReferencingArrangements([first, second])
        let error = #expect(throws: GenerationError.self) {
            try model.kripkeStructures
        }
        #expect(error == .invalidDependency(message: "Duplicate instance detected"))
    }

    /// Test that a nested arrangement without an output structure is rejected.
    @Test
    func testMissingNestedArrangementStructureThrows() throws {
        let nestedPath = self.machineScope.appendingPathComponent("Missing.arrangement", isDirectory: true)
        try self.manager.createDirectory(at: nestedPath, withIntermediateDirectories: true)
        let reference = ArrangementReference(name: "Missing_inst", path: nestedPath.path, mappings: [])
        let model = self.modelReferencingArrangements([reference])
        let error = #expect(throws: GenerationError.self) {
            try model.kripkeStructures
        }
        #expect(
            error == .invalidDependency(message: "The Missing_inst instance is missing a Kripke structure")
        )
    }

    /// Test that an invalid nested-arrangement instance name is rejected.
    @Test
    func testInvalidNestedArrangementInstanceNameThrows() throws {
        let nestedPath = self.machineScope.appendingPathComponent("Nested.arrangement", isDirectory: true)
        try self.createNestedArrangement(at: nestedPath)
        let reference = ArrangementReference(name: "invalid name", path: nestedPath.path, mappings: [])
        let model = self.modelReferencingArrangements([reference])

        let error = #expect(throws: GenerationError.self) {
            try model.kripkeStructures
        }
        #expect(error == .invalidFormat(message: "The invalid name instance has an invalid format"))
    }

    /// Test that an arrangement instance cannot duplicate a nested machine instance.
    @Test
    func testDuplicateNestedArrangementInstanceThrows() throws {
        let nestedPath = self.machineScope.appendingPathComponent(
            "PingMachine.arrangement",
            isDirectory: true
        )
        try self.createNestedArrangement(at: nestedPath)
        let reference = ArrangementReference(name: "PingMachine_inst", path: nestedPath.path, mappings: [])
        let model = self.modelReferencingArrangements([reference])
        let error = #expect(throws: GenerationError.self) {
            try model.kripkeStructures
        }
        #expect(
            error
                == .invalidDependency(
                    message: "The PingMachine_inst instance has a duplicate Kripke structure"
                )
        )
    }

    /// Test the URL helper's suffix, missing-file, and directory checks.
    @Test
    func testHasKripkeStructureChecksSuffixAndFileType() throws {
        #expect(self.pingMachineFolder.hasKripkeStructure(suffix: ".machine"))
        #expect(!self.pingMachineFolder.hasKripkeStructure(suffix: ".arrangement"))
        try self.manager.removeItem(at: self.pingMachineKripkeStructure)
        #expect(!self.pingMachineFolder.hasKripkeStructure(suffix: ".machine"))
        try self.manager.createDirectory(
            at: self.pingMachineKripkeStructure,
            withIntermediateDirectories: false
        )
        #expect(!self.pingMachineFolder.hasKripkeStructure(suffix: ".machine"))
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
