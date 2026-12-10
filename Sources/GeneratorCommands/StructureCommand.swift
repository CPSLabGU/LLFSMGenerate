import ArgumentParser
import Foundation
import JavascriptModel
import VHDLArrangementStructures
import VHDLKripkeStructures
import VHDLKripkeStructureStorage
import VHDLMachines
import VHDLMachineTransformations
import VHDLParsing

/// The command to generate Arrangement Kripke Structures.
public struct StructureCommand: AsyncParsableCommand {

    /// The configuration of this command.
    public static let configuration = CommandConfiguration(
        commandName: "structure",
        abstract:
            "Generate an arrangements Kripke structure from its composable parts "
            + "(machines and sub-arrangements)."
    )

    /// The raw path to the arrangement directory.
    @ArgumentParser.Argument(help: "The path to the arrangement.")
    @usableFromInline var path: String

    /// The computation engine to use for generating Kripke structures.
    @Option(name: .shortAndLong, help: "The computation engine to use for generating Kripke structures.")
    @usableFromInline var engine: Engine = .default

    /// The path to the JS model file.
    @inlinable var model: URL {
        self.url.appendingPathComponent("model.json", isDirectory: false)
    }

    /// The destination directory for the Kripke structure.
    @inlinable var output: URL {
        self.url.appendingPathComponent("output.json", isDirectory: false)
    }

    /// The path to the arrangement directory.
    @inlinable var url: URL {
        URL(fileURLWithPath: self.path, isDirectory: true)
    }

    /// Creates a new instance of the `StructureCommand`.
    @inlinable
    public init() {}

    /// The main entry point for the command execution.
    @inlinable
    public func run() async throws {
        let decoder = JSONDecoder()
        let modelData = try Data(contentsOf: self.model)
        let model = try decoder.decode(ArrangementModel.self, from: modelData)
        let arrangement = try Arrangement(model: model, arrangement: self.url)
        let dependentStores = try await model.stores
        let combinedStore = InMemoryStore()
        try await arrangement.buildKripkeStructure(
            componentStores: dependentStores,
            into: combinedStore,
            engine: .default
        )
        let kripkeStructure = try await KripkeStructure(store: combinedStore)
        print("Nodes: \(kripkeStructure.nodes.count)")
        print("Edges: \(kripkeStructure.edges.reduce(0) { $0 + $1.value.count })")
        // let kripkeStructure = await KripkeStructure(
        //     arrangement: arrangement,
        //     kripkeStructures: dependencies,
        //     engine: self.engine
        // )
        let manager = FileManager.default
        if manager.fileExists(atPath: self.output.path) {
            try manager.removeItem(at: self.output)
        }
        let encoder = JSONEncoder()
        let data = try encoder.encode(kripkeStructure)
        guard manager.createFile(atPath: self.output.path, contents: data) else {
            throw GenerationError.invalidGeneration(
                message: "Failed to write Kripke structure to \(self.output.path)"
            )
        }
    }

}

/// Add helper for finding Kripke structures.
extension ArrangementModel {

    /// Get stores.
    @inlinable var stores: [LLFSMInstance: any KripkeStructureStore] {
        get async throws {
            let dependencies = try self.kripkeStructures
            var types: [VariableName: InMemoryStore] = [:]
            for (instance, structure) in dependencies where types[instance.type] == nil {
                let store = InMemoryStore()
                try await store.load(structure: structure)
                types[instance.type] = store
            }
            return Dictionary(
                // swiftlint:disable:next force_unwrapping
                uniqueKeysWithValues: dependencies.map { ($0.key, types[$0.key.type]!) }
            )
        }
    }

    /// The kripke structures for each instance inside the arrangement model (recursive).
    @inlinable var kripkeStructures: [LLFSMInstance: KripkeStructure] {
        get throws {
            let decoder = JSONDecoder()
            let machines = try self.machines.map {
                let path = URL(fileURLWithPath: $0.path, isDirectory: true)
                guard path.hasKripkeStructure(suffix: ".machine") else {
                    throw GenerationError.invalidDependency(
                        message: "The \($0.name) instance is missing a Kripke structure"
                    )
                }
                guard
                    let type = VariableName(
                        rawValue: String(path.lastPathComponent.dropLast(".machine".count))
                    ), let instance = VariableName(rawValue: $0.name)
                else {
                    throw GenerationError.invalidFormat(
                        message: "The \($0.name) instance has an invalid format"
                    )
                }
                let url = path.appendingPathComponent("output.json", isDirectory: false)
                let kripkeStructureData = try Data(contentsOf: url)
                let kripkeStructure = try decoder.decode(KripkeStructure.self, from: kripkeStructureData)
                return (LLFSMInstance(name: instance, type: type), kripkeStructure)
            }
            var kripkeStructuresDictionary = try Dictionary(machines) { _, _ throws in
                throw GenerationError.invalidDependency(message: "Duplicate machine instances found.")
            }
            // swiftlint:disable:next closure_body_length
            try self.arrangements.forEach { (new: ArrangementReference) in
                let path = URL(fileURLWithPath: new.path, isDirectory: true)
                guard path.hasKripkeStructure(suffix: ".arrangement") else {
                    throw GenerationError.invalidDependency(
                        message: "The \(new.name) instance is missing a Kripke structure"
                    )
                }
                guard
                    let type = VariableName(
                        rawValue: String(path.lastPathComponent.dropLast(".arrangement".count))
                    ), let instance = VariableName(rawValue: new.name)
                else {
                    throw GenerationError.invalidFormat(
                        message: "The \(new.name) instance has an invalid format"
                    )
                }
                let kripkeStructurePath = path.appendingPathComponent("output.json", isDirectory: false)
                let kripkeStructureData = try Data(contentsOf: kripkeStructurePath)
                let kripkeStructure = try decoder.decode(KripkeStructure.self, from: kripkeStructureData)
                let modelPath = path.appendingPathComponent("model.json", isDirectory: false)
                let modelData = try Data(contentsOf: modelPath)
                let model = try decoder.decode(ArrangementModel.self, from: modelData)
                try kripkeStructuresDictionary.merge(try model.kripkeStructures) { _, _ in
                    throw GenerationError.invalidDependency(message: "Duplicate instance detected")
                }
                let instanceObj = LLFSMInstance(name: instance, type: type)
                guard kripkeStructuresDictionary[instanceObj] == nil else {
                    throw GenerationError.invalidDependency(
                        message: "The \(new.name) instance has a duplicate Kripke structure"
                    )
                }
                kripkeStructuresDictionary[instanceObj] = kripkeStructure
            }
            return kripkeStructuresDictionary
        }
    }
}

/// Add helper for finding Kripke structures in URLs.
extension URL {
    /// Whether the entity at this URL has a Kripke structure.
    @inlinable
    func hasKripkeStructure(suffix: String) -> Bool {
        guard self.lastPathComponent.hasSuffix(suffix) else {
            return false
        }
        let url = self.appendingPathComponent("output.json", isDirectory: false)
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        return manager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}

/// Add `ExpressibleByArgument` conformance to `Engine`.
extension Engine: @retroactive ExpressibleByArgument {}
