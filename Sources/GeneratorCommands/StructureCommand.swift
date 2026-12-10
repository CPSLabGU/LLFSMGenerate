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
        self.url.appendingPathComponent("output.stream", isDirectory: false)
    }

    /// The path to the arrangement directory.
    @inlinable var url: URL {
        URL(fileURLWithPath: self.path, isDirectory: true)
    }

    /// The path to the build folder.
    @inlinable var buildFolder: URL {
        self.url.appendingPathComponent("build", isDirectory: true)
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
        let manager = FileManager.default
        if !manager.fileExists(atPath: self.buildFolder.path) {
            try manager.createDirectory(
                at: self.buildFolder,
                withIntermediateDirectories: true,
                attributes: nil
            )
        }
        print("Reading Dependent Kripke structures...")
        let clock = ContinuousClock()
        var dependentStores: [LLFSMInstance: any KripkeStructureStore] = [:]
        let elapsedTime = try await clock.measure {
            dependentStores = try await model.stores(buildFolder: self.buildFolder)
        }
        print("Done! Elapsed time: \(elapsedTime)")
        let url = self.buildFolder.appendingPathComponent("combined.db", isDirectory: false)
        let combinedStore = try SQLiteStore(fileURL: url, reset: true)
        try await arrangement.buildKripkeStructure(
            componentStores: dependentStores,
            into: combinedStore,
            engine: .default
        )
        // let kripkeStructure = await KripkeStructure(
        //     arrangement: arrangement,
        //     kripkeStructures: dependencies,
        //     engine: self.engine
        // )
        print("Writing combined structure to:\n\(self.output.path)")
        let writeTime = try await clock.measure {
            try await combinedStore.writeJSONLines(to: self.output, encoder: JSONEncoder(), pageSize: 4096)
        }
        print("Done writing combined structure. Elapsed time: \(writeTime)")
        // guard manager.createFile(atPath: self.output.path, contents: data) else {
        //     throw GenerationError.invalidGeneration(
        //         message: "Failed to write Kripke structure to \(self.output.path)"
        //     )
        // }
    }

}

/// Add helper for finding Kripke structures.
extension ArrangementModel {

    /// All of the instances carrying kripke structures in the arrangement model.
    @inlinable var instances: [LLFSMInstance] {
        get throws {
            let machines = try self.machines.map {
                let path = URL(fileURLWithPath: $0.path, isDirectory: true)
                guard path.path.hasSuffix(".machine") else {
                    throw GenerationError.invalidDependency(
                        message: "The \($0.name) instance is missing a Kripke structure"
                    )
                }
                guard
                    let type = VariableName(
                        rawValue: String(path.lastPathComponent.dropLast(".machine".count))
                    ),
                    let reference = VariableName(rawValue: $0.name)
                else {
                    throw GenerationError.invalidFormat(
                        message: "The \($0.name) instance has an invalid format"
                    )
                }
                return MachineInstance(name: reference, type: type)
            }
            let arrangements = try self.arrangements.map {
                let path = URL(fileURLWithPath: $0.path, isDirectory: true)
                guard path.path.hasSuffix(".arrangement") else {
                    throw GenerationError.invalidDependency(
                        message: "The \($0.name) instance is missing a Kripke structure"
                    )
                }
                guard
                    let type = VariableName(
                        rawValue: String(path.lastPathComponent.dropLast(".arrangement".count))
                    ),
                    let reference = VariableName(rawValue: $0.name)
                else {
                    throw GenerationError.invalidFormat(
                        message: "The \($0.name) instance has an invalid format"
                    )
                }
                return ArrangementInstance(name: reference, type: type)
            }
            let machinesSet = Set(machines)
            let arrangementsSet = Set(arrangements)
            guard machinesSet.count == machines.count, arrangementsSet.count == arrangements.count,
                machinesSet.isDisjoint(with: arrangementsSet)
            else {
                throw GenerationError.invalidDependency(
                    message: "There are overlapping machine and arrangement instances"
                )
            }
            return machines + arrangements
        }
    }

    /// The kripke structures for each instance inside the arrangement model (recursive).
    @inlinable var kripkeStructures: [LLFSMInstance: KripkeStructure] {
        get throws {
            let decoder = JSONDecoder()
            let machines = try self.machines.map {
                let path = URL(fileURLWithPath: $0.path, isDirectory: true)
                guard path.hasKripkeStructure(suffix: ".machine", fileName: "output.json") else {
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
                guard path.hasKripkeStructure(suffix: ".arrangement", fileName: "output.json") else {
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

    // swiftlint:disable function_body_length

    /// Stores implementation with accumulator `types`.
    @inlinable
    func stores(buildFolder: URL, types: inout [VariableName: any KripkeStructureStore]) async throws {
        let decoder = JSONDecoder()
        for machine in self.machines {
            let path = URL(fileURLWithPath: machine.path, isDirectory: true)
            guard path.hasKripkeStructure(suffix: ".machine", fileName: "output.json") else {
                throw GenerationError.invalidDependency(
                    message: "The \(machine.name) instance is missing a Kripke structure"
                )
            }
            guard
                let type = VariableName(
                    rawValue: String(path.lastPathComponent.dropLast(".machine".count))
                )
            else {
                throw GenerationError.invalidFormat(
                    message: "The \(machine.name) instance has an invalid format"
                )
            }
            guard types[type] == nil else {
                continue
            }
            let url = path.appendingPathComponent("output.json", isDirectory: false)
            let kripkeStructureData = try Data(contentsOf: url)
            let kripkeStructure = try decoder.decode(KripkeStructure.self, from: kripkeStructureData)
            let storeURL = buildFolder.appendingPathComponent("\(type).db", isDirectory: false)
            let store = try SQLiteStore(fileURL: storeURL, reset: true)
            try await store.load(structure: kripkeStructure)
            types[type] = store
        }
        // swiftlint:disable:next closure_body_length
        for new in self.arrangements {
            let path = URL(fileURLWithPath: new.path, isDirectory: true)
            guard path.hasKripkeStructure(suffix: ".arrangement", fileName: "output.stream") else {
                throw GenerationError.invalidDependency(
                    message: "The \(new.name) instance is missing a Kripke structure"
                )
            }
            guard
                let type = VariableName(
                    rawValue: String(path.lastPathComponent.dropLast(".arrangement".count))
                )
            else {
                throw GenerationError.invalidFormat(
                    message: "The \(new.name) instance has an invalid format"
                )
            }
            guard types[type] == nil else {
                continue
            }
            let kripkeStructurePath = path.appendingPathComponent("output.stream", isDirectory: false)
            let storeURL = buildFolder.appendingPathComponent("\(type).db", isDirectory: false)
            let store = try await SQLiteStore(
                contentsOfJSONLines: kripkeStructurePath,
                decoder: decoder,
                fileURL: storeURL,
                reset: true
            )
            types[type] = store
        }
    }

    // swiftlint:enable function_body_length

    /// Get stores.
    @inlinable
    func stores(buildFolder: URL) async throws -> [LLFSMInstance: any KripkeStructureStore] {
        var types: [VariableName: any KripkeStructureStore] = [:]
        try await self.stores(buildFolder: buildFolder, types: &types)
        let stores = try self.instances.map {
            guard let store = types[$0.type] else {
                throw GenerationError.invalidDependency(
                    message: "The \($0.name) instance is missing a Kripke structure"
                )
            }
            return ($0, store)
        }
        return Dictionary(uniqueKeysWithValues: stores)
    }
}

/// Add helper for finding Kripke structures in URLs.
extension URL {
    /// Whether the entity at this URL has a Kripke structure.
    @inlinable
    func hasKripkeStructure(suffix: String, fileName: String) -> Bool {
        guard self.lastPathComponent.hasSuffix(suffix) else {
            return false
        }
        let url = self.appendingPathComponent(fileName, isDirectory: false)
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        return manager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}

/// Add `ExpressibleByArgument` conformance to `Engine`.
extension Engine: @retroactive ExpressibleByArgument {}
