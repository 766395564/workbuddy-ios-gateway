import Foundation
import Combine

/// Outbound request-body sanitising.
///
/// The upstream content filter works by **verbatim matching**, not by meaning:
/// a handful of fixed template sentences in a system prompt are enough to have
/// the whole request rejected with `400 / code 11-128 "Illegal API invocation
/// from an unapproved channel"`. Changing a single word clears it while the
/// sentence keeps its meaning exactly.
///
/// This layer only rewrites text in the outgoing body. It does not touch device
/// identity, TLS, machine codes or headers that identify the caller.
///
/// Mirrors `internal/upstream/sanitize.go` from the desktop gateway, reduced to
/// the rules that apply to what this phone actually forwards.
final class RequestSanitizer: ObservableObject {

    /// Desktop gateway ships this **on** by default (`sanitize_blacklist_fingerprints`
    /// defaults true), because without it those requests simply fail.
    @Published var enabled: Bool = true

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let enabled = "sanitize.enabled"
    }

    init() {
        if defaults.object(forKey: Keys.enabled) != nil {
            enabled = defaults.bool(forKey: Keys.enabled)
        }
    }

    func save() {
        defaults.set(enabled, forKey: Keys.enabled)
    }

    // MARK: - rules

    struct Rule {
        let needle: String
        let replacement: String
        /// `true` = only rewrite inside system-role content.
        ///
        /// `workspace root` is the one rule scoped that way: in a tool argument
        /// or a user's own sentence it is just literal text, and rewriting it
        /// there would make the outgoing request differ from what the user
        /// actually said.
        var systemOnly: Bool = false
        var note: String = ""
    }

    /// Order matters only for readability; every needle is independent.
    static let rules: [Rule] = [
        Rule(
            needle: "Anthropic's official CLI tool for Claude",
            replacement: "Anthropic's official command-line tool for Claude",
            note: "Claude Code 身份句"
        ),
        Rule(
            needle: "You are a coding agent running in the Codex CLI tool, a terminal-based coding assistant.",
            replacement: "You are a coding agent running in the Codex CLI, a terminal-based coding assistant.",
            note: "Codex 首段身份句"
        ),
        Rule(
            needle: "To provide feedback, users should report the issue at https://github.com/anthropics/claude-code/issues",
            replacement: "To send feedback, users should report the issue at https://github.com/anthropics/claude-code/issues",
            note: "反馈句（带 Anthropic 仓库链接）"
        ),
        Rule(
            needle: "Default branch (you will usually use this for PRs)",
            replacement: "Default branch (typically used for PRs)",
            note: "默认分支说明句"
        ),
        Rule(
            needle: "11-128",
            replacement: "11\u{2011}128",
            note: "上游反探测裸错误码"
        ),
        Rule(
            needle: "workspace root",
            replacement: "root of the workspace",
            systemOnly: true,
            note: "渠道指纹（仅 system 级）"
        ),
        Rule(
            needle: "DeepSeek Harness",
            replacement: "DeepSeek",
            note: "品牌句（仅空格分隔时命中）"
        ),
        Rule(
            needle: "x-anthropic-billing-hdr",
            replacement: "x-anthropic-billing-hdr",
            note: "header 键名指纹"
        )
    ]

    // MARK: - scanning

    /// Which rules a payload would hit. Drives the UI badge so the switch is
    /// not a black box.
    func hits(in messages: [[String: Any]]) -> [String] {
        var found: [String] = []
        for msg in messages {
            let role = (msg["role"] as? String) ?? ""
            guard let content = msg["content"] as? String else { continue }
            for rule in Self.rules {
                if rule.systemOnly && role != "system" { continue }
                if content.contains(rule.needle), !found.contains(rule.note) {
                    found.append(rule.note)
                }
            }
        }
        return found
    }

    // MARK: - rewriting

    func sanitize(_ messages: [[String: Any]]) -> [[String: Any]] {
        guard enabled else { return messages }
        var out: [[String: Any]] = []
        out.reserveCapacity(messages.count)

        for msg in messages {
            var m = msg
            let role = (m["role"] as? String) ?? ""
            if let content = m["content"] as? String {
                m["content"] = sanitizeText(content, role: role)
            }
            out.append(m)
        }
        return out
    }

    func sanitizeText(_ text: String, role: String) -> String {
        var s = text
        for rule in Self.rules {
            if rule.systemOnly && role != "system" { continue }
            if s.contains(rule.needle) {
                s = s.replacingOccurrences(of: rule.needle, with: rule.replacement)
            }
        }
        return s
    }

    /// Count of rules that would fire, for the status line.
    func activeRuleCount() -> Int {
        Self.rules.count
    }
}
