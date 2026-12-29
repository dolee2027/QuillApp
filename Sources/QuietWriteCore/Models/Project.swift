// Copyright 2026 Quill contributors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation

public struct ProjectInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var schemaVersion: Int
    public var createdAt: Date

    public init(id: String = IDGen.new("proj"), name: String, schemaVersion: Int = FormatVersion.current, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
    }
}

public enum OutlineNodeKind: String, Codable, Sendable {
    case folder
    case section
}

public enum SectionStatus: String, Codable, CaseIterable, Sendable {
    case draft
    case revising
    case done

    public var displayName: String {
        switch self {
        case .draft: return "草稿"
        case .revising: return "修改中"
        case .done: return "完成"
        }
    }
}

public struct OutlineNode: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var kind: OutlineNodeKind
    public var synopsis: String
    public var status: SectionStatus
    public var wordTarget: Int?
    /// 资料库条目使用：创建时间（写作大纲节点为 nil）。与写作侧共用同一节点格式。
    public var createdAt: Date?
    public var children: [OutlineNode]

    public init(id: String = IDGen.new("node"),
                title: String,
                kind: OutlineNodeKind,
                synopsis: String = "",
                status: SectionStatus = .draft,
                wordTarget: Int? = nil,
                createdAt: Date? = nil,
                children: [OutlineNode] = []) {
        self.id = id
        self.title = title
        self.kind = kind
        self.synopsis = synopsis
        self.status = status
        self.wordTarget = wordTarget
        self.createdAt = createdAt
        self.children = children
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "未命名"
        kind = try c.decodeIfPresent(OutlineNodeKind.self, forKey: .kind) ?? .section
        synopsis = try c.decodeIfPresent(String.self, forKey: .synopsis) ?? ""
        status = try c.decodeIfPresent(SectionStatus.self, forKey: .status) ?? .draft
        wordTarget = try c.decodeIfPresent(Int.self, forKey: .wordTarget)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        children = try c.decodeIfPresent([OutlineNode].self, forKey: .children) ?? []
    }
}

public enum OutlineTree {
    public static func sections(in nodes: [OutlineNode]) -> [OutlineNode] {
        nodes.flatMap { node in
            node.kind == .section ? [node] : sections(in: node.children)
        }
    }

    public static func sectionIDs(in nodes: [OutlineNode]) -> [String] {
        sections(in: nodes).map { $0.id }
    }

    public static func path(in nodes: [OutlineNode], to id: String) -> [OutlineNode]? {
        for node in nodes {
            if node.id == id { return [node] }
            if let sub = path(in: node.children, to: id) {
                return [node] + sub
            }
        }
        return nil
    }

    public static func node(in nodes: [OutlineNode], id: String) -> OutlineNode? {
        path(in: nodes, to: id)?.last
    }

    @discardableResult
    public static func update(_ nodes: inout [OutlineNode], id: String, _ transform: (inout OutlineNode) -> Void) -> Bool {
        for index in nodes.indices {
            if nodes[index].id == id {
                transform(&nodes[index])
                return true
            }
            if update(&nodes[index].children, id: id, transform) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public static func remove(_ nodes: inout [OutlineNode], id: String) -> OutlineNode? {
        for index in nodes.indices {
            if nodes[index].id == id {
                return nodes.remove(at: index)
            }
            if let removed = remove(&nodes[index].children, id: id) {
                return removed
            }
        }
        return nil
    }

    @discardableResult
    public static func insert(_ nodes: inout [OutlineNode], _ node: OutlineNode, parentID: String?, at index: Int? = nil) -> Bool {
        guard let parentID else {
            let i = min(max(index ?? nodes.count, 0), nodes.count)
            nodes.insert(node, at: i)
            return true
        }
        for i in nodes.indices {
            if nodes[i].id == parentID {
                let pos = min(max(index ?? nodes[i].children.count, 0), nodes[i].children.count)
                nodes[i].children.insert(node, at: pos)
                return true
            }
            if insert(&nodes[i].children, node, parentID: parentID, at: index) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public static func move(_ nodes: inout [OutlineNode], nodeID: String, toParentID parentID: String?, at index: Int?) -> Bool {
        if let parentID {
            guard let moving = node(in: nodes, id: nodeID) else { return false }
            if moving.id == parentID || contains(moving, id: parentID) {
                return false
            }
        }
        guard let removed = remove(&nodes, id: nodeID) else { return false }
        let ok = insert(&nodes, removed, parentID: parentID, at: index)
        if !ok {
            insert(&nodes, removed, parentID: nil, at: nil)
        }
        return ok
    }

    private static func contains(_ node: OutlineNode, id: String) -> Bool {
        for child in node.children {
            if child.id == id || contains(child, id: id) { return true }
        }
        return false
    }

    /// Parent id of the node, or nil if it sits at the root.
    public static func parentID(in nodes: [OutlineNode], of id: String) -> String? {
        func find(_ list: [OutlineNode], parent: String?) -> String?? {
            for node in list {
                if node.id == id { return .some(parent) }
                if let found = find(node.children, parent: node.id) {
                    return .some(found)
                }
            }
            return nil
        }
        return (find(nodes, parent: nil) ?? nil)
    }

    public static func index(in nodes: [OutlineNode], of id: String) -> (parentID: String?, index: Int)? {
        for (i, node) in nodes.enumerated() where node.id == id {
            return (nil, i)
        }
        for node in nodes {
            if let found = index(in: node.children, of: id) {
                return (node.id, found.index)
            }
        }
        return nil
    }
}
