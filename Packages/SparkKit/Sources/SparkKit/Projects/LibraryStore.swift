import Foundation
import Observation

/// Characters, locations and props of a project.
@MainActor
@Observable
public final class LibraryStore {
    public private(set) var entities: [LibraryEntity] = []
    public var lastError: String?
    /// Asset id → URL, for thumbnails and @mention references.
    public private(set) var assetURLs: [String: String] = [:]
    /// The server keeps a name in the screenplay per entry (`ServerInfo.libraryScriptName`), read
    /// at `load`. False: Namn i manuset is not offered and never sent (an older server refuses it).
    public private(set) var scriptNameSupported = false

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let projectId: String

    public init(api: APIClient, projectId: String) {
        self.api = api
        self.projectId = projectId
    }

    public func entities(of kind: LibraryEntity.Kind) -> [LibraryEntity] {
        entities.filter { $0.kind == kind }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public var mentionCandidates: [Mentions.Candidate] { Mentions.candidates(from: entities) }

    public func load() async {
        do {
            entities = try await api.library(projectId: projectId)
            lastError = nil
            scriptNameSupported = await api.serverKnowsLibraryScriptName()
            await resolveThumbnails()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// URL of the first reference image, if resolved.
    public func thumbnailURL(for entity: LibraryEntity) -> String? {
        entity.referenceAssetIds.lazy.compactMap { self.assetURLs[$0] }.first
    }

    /// Reference URLs for asset ids, fetching unknown ones.
    public func urls(for assetIds: [String]) async -> [String] {
        var result: [String] = []
        for id in assetIds {
            if let url = assetURLs[id] { result.append(url); continue }
            if let asset = try? await api.asset(id) {
                assetURLs[id] = asset.url
                result.append(asset.url)
            }
        }
        return result
    }

    private func resolveThumbnails() async {
        let firsts = entities.compactMap(\.referenceAssetIds.first).filter { assetURLs[$0] == nil }
        _ = await urls(for: Array(Set(firsts)))
    }

    /// Creates an entity whose reference is the given media URL (e.g. a canvas image).
    @discardableResult
    public func create(_ kind: LibraryEntity.Kind, name: String, description: String? = nil,
                       referenceURL: String? = nil) async -> LibraryEntity? {
        do {
            var refs: [String] = []
            if let referenceURL {
                let asset = try await api.lookupAsset(url: referenceURL)
                assetURLs[asset.id] = asset.url
                refs = [asset.id]
            }
            let entity = try await api.createEntity(kind, projectId: projectId, name: name,
                                                    description: description, referenceAssetIds: refs)
            entities.append(entity)
            lastError = nil
            return entity
        } catch APIError.server(404, _, _) {
            lastError = L("library.reference.notAnAsset")
        } catch {
            lastError = error.localizedDescription
        }
        return nil
    }

    /// What adding a reference did: it was added, the picture was already one (nothing was
    /// sent), or it failed (`lastError` says why).
    public enum ReferenceResult: Sendable, Equatable { case added, alreadyThere, failed }

    /// Appends a media URL as an extra reference image of an entity; says what it did, and the
    /// picture's asset id (for ⌘Z).
    @discardableResult
    public func addReference(url: String, to entityId: String) async -> (result: ReferenceResult, assetId: String?) {
        guard let entity = entities.first(where: { $0.id == entityId }) else { return (.failed, nil) }
        do {
            let asset = try await api.lookupAsset(url: url)
            assetURLs[asset.id] = asset.url
            guard !entity.referenceAssetIds.contains(asset.id) else { return (.alreadyThere, asset.id) }
            replace(try await api.updateEntity(entity, referenceAssetIds: entity.referenceAssetIds + [asset.id]))
            lastError = nil
            return (.added, asset.id)
        } catch APIError.server(404, _, _) {
            lastError = L("library.reference.notAnAsset")
        } catch {
            lastError = error.localizedDescription
        }
        return (.failed, nil)
    }

    /// Puts an asset back as a reference of an entity (⌘Z of a removal, ⇧⌘Z of an addition).
    @discardableResult
    public func addReference(assetId: String, to entityId: String) async -> Bool {
        guard let entity = entities.first(where: { $0.id == entityId }) else { return false }
        guard !entity.referenceAssetIds.contains(assetId) else { return true }
        do {
            replace(try await api.updateEntity(entity, referenceAssetIds: entity.referenceAssetIds + [assetId]))
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Removes one reference image from an entity (the asset itself is kept).
    @discardableResult
    public func removeReference(assetId: String, from entityId: String) async -> Bool {
        guard let entity = entities.first(where: { $0.id == entityId }),
              entity.referenceAssetIds.contains(assetId) else { return false }
        do {
            replace(try await api.updateEntity(entity, referenceAssetIds: entity.referenceAssetIds.filter { $0 != assetId }))
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Makes sure the URLs of all reference images of an entity and its states are known.
    public func resolveReferences(of entityId: String) async {
        guard let entity = entities.first(where: { $0.id == entityId }) else { return }
        let ids = entity.referenceAssetIds + (entity.states ?? []).flatMap(\.referenceAssetIds)
        _ = await urls(for: ids.filter { assetURLs[$0] == nil })
    }

    // MARK: States

    @discardableResult
    public func addState(to entityId: String, label: String, description: String? = nil,
                         referenceURL: String? = nil) async -> LibraryEntity.State? {
        guard var entity = entities.first(where: { $0.id == entityId }) else { return nil }
        do {
            var refs: [String] = []
            if let referenceURL {
                let asset = try await api.lookupAsset(url: referenceURL)
                assetURLs[asset.id] = asset.url
                refs = [asset.id]
            }
            let state = try await api.createEntityState(for: entity, label: label, description: description,
                                                        referenceAssetIds: refs)
            entity.states = (entity.states ?? []) + [state]
            replace(entity)
            lastError = nil
            return state
        } catch APIError.server(404, _, _) {
            lastError = L("library.reference.notAnAsset")
        } catch {
            lastError = error.localizedDescription
        }
        return nil
    }

    @discardableResult
    public func updateState(_ stateId: String, label: String? = nil, description: String? = nil) async -> Bool {
        do {
            replaceState(try await api.updateEntityState(stateId, label: label, description: description))
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func deleteState(_ stateId: String) async {
        do {
            try await api.deleteEntityState(stateId)
            for i in entities.indices { entities[i].states?.removeAll { $0.id == stateId } }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The asset id that was added; nil when the picture already was one (no error) or it failed.
    @discardableResult
    public func addStateReference(url: String, to stateId: String) async -> String? {
        guard let state = state(stateId) else { return nil }
        do {
            let asset = try await api.lookupAsset(url: url)
            assetURLs[asset.id] = asset.url
            guard !state.referenceAssetIds.contains(asset.id) else { lastError = nil; return nil }
            replaceState(try await api.updateEntityState(stateId, referenceAssetIds: state.referenceAssetIds + [asset.id]))
            lastError = nil
            return asset.id
        } catch APIError.server(404, _, _) {
            lastError = L("library.reference.notAnAsset")
        } catch {
            lastError = error.localizedDescription
        }
        return nil
    }

    @discardableResult
    public func addStateReference(assetId: String, to stateId: String) async -> Bool {
        guard let state = state(stateId) else { return false }
        guard !state.referenceAssetIds.contains(assetId) else { return true }
        do {
            replaceState(try await api.updateEntityState(stateId, referenceAssetIds: state.referenceAssetIds + [assetId]))
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func removeStateReference(assetId: String, from stateId: String) async -> Bool {
        guard let state = state(stateId), state.referenceAssetIds.contains(assetId) else { return false }
        do {
            replaceState(try await api.updateEntityState(
                stateId, referenceAssetIds: state.referenceAssetIds.filter { $0 != assetId }))
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func state(_ id: String) -> LibraryEntity.State? {
        entities.lazy.compactMap { $0.states?.first { $0.id == id } }.first
    }

    private func replaceState(_ state: LibraryEntity.State) {
        for i in entities.indices {
            if let j = entities[i].states?.firstIndex(where: { $0.id == state.id }) { entities[i].states?[j] = state }
        }
    }

    /// True when the server took it; false (with `lastError`) and nothing changed when not.
    @discardableResult
    /// Nil leaves a field as it is; `scriptName: ""` clears the name in the screenplay. The name in
    /// the screenplay goes only to a server that keeps it (`APIClient.updateEntity`).
    public func update(_ entityId: String, name: String?, description: String?, scriptName: String? = nil) async -> Bool {
        guard let entity = entities.first(where: { $0.id == entityId }) else { return false }
        do {
            replace(try await api.updateEntity(entity, name: name, description: description, scriptName: scriptName))
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func delete(_ entityId: String) async {
        guard let entity = entities.first(where: { $0.id == entityId }) else { return }
        do {
            try await api.deleteEntity(entity)
            entities.removeAll { $0.id == entityId }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func replace(_ entity: LibraryEntity) {
        if let i = entities.firstIndex(where: { $0.id == entity.id }) { entities[i] = entity } else { entities.append(entity) }
    }
}
