import Foundation
import Testing
@testable import XdiveCore

@Suite struct HarnessAndBYOTests {
    @Test func decodeAndProbeHarnessesNonInvasively() throws {
        let json = """
        {
          "schema_version": 1,
          "harnesses": [
            {
              "id": "opencode",
              "name": "OpenCode",
              "category": "cli",
              "binaries": ["opencode"],
              "app_bundles": [],
              "protocols": ["mcp", "acp"],
              "status_args": ["--version"],
              "connect_hint": "Connect via MCP",
              "default_socket_env": "OPENCODE_SOCKET"
            },
            {
              "id": "cursor",
              "name": "Cursor",
              "category": "ide",
              "binaries": ["cursor"],
              "app_bundles": ["Cursor.app"],
              "protocols": ["mcp"],
              "status_args": ["--version"],
              "connect_hint": "Add MCP in Cursor",
              "default_socket_env": "CURSOR_SOCKET"
            },
            {
              "id": "aider",
              "name": "Aider",
              "category": "cli",
              "binaries": ["aider"],
              "app_bundles": [],
              "protocols": ["openai-compat"],
              "status_args": ["--version"],
              "connect_hint": "Point Aider at local endpoint",
              "default_socket_env": "AIDER_SOCKET"
            },
            {
              "id": "custom-acp",
              "name": "Custom ACP",
              "category": "protocol",
              "binaries": [],
              "app_bundles": [],
              "protocols": ["acp"],
              "status_args": [],
              "connect_hint": "Any ACP harness",
              "default_socket_env": "CUSTOM_ACP_SOCKET"
            }
          ]
        }
        """

        let defs = try HarnessCatalog.decode(Data(json.utf8))
        #expect(defs.count == 4)

        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xdive-v80-7-\(UUID().uuidString)")
        let binDir = root.appendingPathComponent("bin")
        let appsDir = root.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let marker = root.appendingPathComponent("must-not-execute")
        let opencodeBin = binDir.appendingPathComponent("opencode")
        try "#!/bin/sh\necho ran > \"\(marker.path)\"\n".write(to: opencodeBin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opencodeBin.path)

        let aiderNonExec = binDir.appendingPathComponent("aider")
        try "#!/bin/sh\nexit 0\n".write(to: aiderNonExec, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: aiderNonExec.path)

        let cursorApp = appsDir.appendingPathComponent("Cursor.app")
        try FileManager.default.createDirectory(at: cursorApp, withIntermediateDirectories: true)

        let probed = HarnessCatalog.probe(
            defs,
            env: ["PATH": binDir.path, "CUSTOM_ACP_SOCKET": "/tmp/acp.sock"],
            home: root.path,
            appsDirs: [appsDir.path],
            isExecutable: { $0.hasPrefix(root.path) && HarnessCatalog.defaultExecutableCheck($0) },
            isAppBundle: { $0.hasPrefix(root.path) && HarnessCatalog.defaultAppBundleCheck($0) }
        )
        let byId = Dictionary(uniqueKeysWithValues: probed.map { ($0.id, $0) })

        #expect(byId["opencode"]?.installed == true)
        #expect(byId["opencode"]?.connectMode == "mcp")
        #expect(byId["opencode"]?.detectedBinary == opencodeBin.path)

        #expect(byId["cursor"]?.installed == true)
        #expect(byId["cursor"]?.detectedApp == cursorApp.path)

        #expect(byId["aider"]?.installed == false)
        #expect(byId["aider"]?.connectMode == "not-installed")

        #expect(byId["custom-acp"]?.installed == true)
        #expect(byId["custom-acp"]?.connectMode == "unix-socket")

        #expect(!FileManager.default.fileExists(atPath: marker.path))

        let installedOnly = HarnessCatalog.detectInstalled(
            defs,
            includeLocalRuntimes: false,
            env: ["PATH": binDir.path, "CUSTOM_ACP_SOCKET": "/tmp/acp.sock"],
            home: root.path,
            appsDirs: [appsDir.path],
            isExecutable: { $0.hasPrefix(root.path) && HarnessCatalog.defaultExecutableCheck($0) },
            isAppBundle: { $0.hasPrefix(root.path) && HarnessCatalog.defaultAppBundleCheck($0) }
        )
        #expect(Set(installedOnly.map(\.id)) == ["opencode", "cursor", "custom-acp"])
    }

    @Test func decodeBYOProviderTemplates() throws {
        let json = """
        {
          "schema_version": 1,
          "providers": [
            {
              "id": "ollama",
              "name": "Ollama",
              "kind": "local",
              "default_base_url": "http://127.0.0.1:11434/v1",
              "api_style": "openai-compatible",
              "requires_api_key": false,
              "example_models": ["qwen3:8b"]
            },
            {
              "id": "muse-glimmer-local",
              "name": "Muse Glimmer 1.5 (30B Local)",
              "kind": "local",
              "default_base_url": "http://127.0.0.1:8182/v1",
              "api_style": "openai-compatible",
              "requires_api_key": false,
              "license": "Apache-2.0",
              "notes": "1M context, computer-use + coding + vision",
              "example_models": ["muse-glimmer-1.5-30b"]
            },
            {
              "id": "openrouter",
              "name": "OpenRouter",
              "kind": "cloud",
              "default_base_url": "https://openrouter.ai/api/v1",
              "api_style": "openai-compatible",
              "requires_api_key": true,
              "example_models": ["anthropic/claude-sonnet-4.5"]
            }
          ]
        }
        """
        let templates = try BYOProviderCatalog.decode(Data(json.utf8))
        #expect(templates.count == 3)
        #expect(templates[0].id == "ollama")
        #expect(templates[0].requiresAPIKey == false)
        #expect(templates[1].id == "muse-glimmer-local")
        #expect(templates[1].defaultBaseURL == "http://127.0.0.1:8182/v1")
        #expect(templates[1].license == "Apache-2.0")
        #expect(templates[1].notes?.contains("1M context") == true)
        #expect(templates[1].exampleModels == ["muse-glimmer-1.5-30b"])
        #expect(templates[2].id == "openrouter")
        #expect(templates[2].requiresAPIKey == true)

        let defaults = BYOProviderCatalog.loadOrDefault(from: [])
        let glimmer = defaults.first(where: { $0.id == "muse-glimmer-local" })
        #expect(glimmer?.name == "Muse Glimmer 1.5 (30B Local)")
        #expect(glimmer?.defaultBaseURL == "http://127.0.0.1:8182/v1")
        #expect(glimmer?.exampleModels.contains("muse-glimmer-1.5-30b") == true)
        #expect(glimmer?.license == "Apache-2.0")
        #expect(glimmer?.notes?.contains("vision") == true)
    }

    @Test func byoModelValidationEnforcesLoopbackHTTPAndSafeKeyRefs() {
        #expect(BYOModelEntry.isLoopbackHost("localhost"))
        #expect(BYOModelEntry.isLoopbackHost("127.0.0.1"))
        #expect(BYOModelEntry.isLoopbackHost("[::1]"))
        #expect(BYOModelEntry.isLoopbackHost("::ffff:127.0.0.1"))
        #expect(!BYOModelEntry.isLoopbackHost("api.openrouter.ai"))
        #expect(!BYOModelEntry.isLoopbackHost("10.0.0.5"))

        let local = BYOModelEntry(
            displayName: "Local Ollama Qwen3",
            providerId: "ollama",
            baseURL: "http://127.0.0.1:11434/v1/",
            modelId: "qwen3:8b"
        )
        if case .success(let normalized) = local.validated() {
            #expect(normalized.baseURL == "http://127.0.0.1:11434/v1")
            #expect(normalized.apiKeyRef == nil)
        } else {
            Issue.record("expected local loopback http URL to pass validation")
        }

        let glimmerLocal = BYOModelEntry(
            displayName: "Muse Glimmer 1.5 (30B Local)",
            providerId: "muse-glimmer-local",
            baseURL: "http://127.0.0.1:8182/v1",
            modelId: "muse-glimmer-1.5-30b"
        )
        if case .success(let normalized) = glimmerLocal.validated() {
            #expect(normalized.baseURL == "http://127.0.0.1:8182/v1")
            #expect(normalized.modelId == "muse-glimmer-1.5-30b")
            #expect(normalized.apiStyle == "openai-compatible")
            #expect(normalized.apiKeyRef == nil)
        } else {
            Issue.record("expected local Muse Glimmer 1.5 loopback http URL to pass validation")
        }

        let cloud = BYOModelEntry(
            displayName: "OpenRouter Sonnet",
            providerId: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            modelId: "anthropic/claude-sonnet-4.5",
            apiKeyRef: BYOModelEntry.makeKeychainAccount(for: "openrouter-sonnet")
        )
        if case .success(let normalized) = cloud.validated() {
            #expect(normalized.apiKeyRef == "BYO_API_KEY_OPENROUTER_SONNET")
        } else {
            Issue.record("expected cloud https URL with Keychain ref to pass validation")
        }

        let remoteHTTP = BYOModelEntry(
            displayName: "Insecure",
            baseURL: "http://api.example.com/v1",
            modelId: "gpt-5"
        )
        #expect(remoteHTTP.validated() == .failure(.nonLoopbackHTTPNotAllowed))

        let embedded = BYOModelEntry(
            displayName: "Embedded Creds",
            baseURL: "https://user:pass@127.0.0.1:8080/v1",
            modelId: "gpt-5"
        )
        #expect(embedded.validated() == .failure(.embeddedCredentialsNotAllowed))

        let badModel = BYOModelEntry(
            displayName: "Bad Model",
            baseURL: "https://api.groq.com/openai/v1",
            modelId: "has spaces"
        )
        #expect(badModel.validated() == .failure(.invalidModelId))

        let badStyle = BYOModelEntry(
            displayName: "Bad Style",
            baseURL: "https://api.groq.com/openai/v1",
            modelId: "llama-3.3-70b",
            apiStyle: "xml-rpc"
        )
        #expect(badStyle.validated() == .failure(.invalidAPIStyle("xml-rpc")))

        let badKeyRef = BYOModelEntry(
            displayName: "Bad Key Ref",
            baseURL: "https://api.groq.com/openai/v1",
            modelId: "llama-3.3-70b",
            apiKeyRef: "bad key with spaces!"
        )
        #expect(badKeyRef.validated() == .failure(.invalidAPIKeyRef))
    }

    @Test func byoModelStoreSupportsUnlimitedEntriesToggleAndRemoval() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xdive-byo-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("byo-models.json")
        let store = BYOModelStore(url: file)

        #expect(store.load().isEmpty)

        for i in 1...10 {
            let entry = BYOModelEntry(
                id: "model-\(i)",
                displayName: "Custom Model \(i)",
                providerId: i % 2 == 0 ? "ollama" : "openrouter",
                baseURL: i % 2 == 0 ? "http://localhost:11434/v1" : "https://openrouter.ai/api/v1",
                modelId: "vendor/model-\(i)",
                apiKeyRef: i % 2 == 0 ? nil : BYOModelEntry.makeKeychainAccount(for: "model-\(i)")
            )
            try store.upsert(entry)
        }

        let loaded = store.load()
        #expect(loaded.count == 10)

        let toggled = try store.setEnabled(id: "model-3", enabled: false)
        #expect(toggled.first(where: { $0.id == "model-3" })?.enabled == false)

        let afterRemove = try store.remove(id: "model-3")
        #expect(afterRemove.count == 9)
        #expect(afterRemove.contains(where: { $0.id == "model-3" }) == false)

        // File permissions must be user-only 0600
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)
    }

    @Test func canonicalRegistryCatalogLoadsWhenPresent() {
        let harnesses = HarnessCatalog.load()
        let providers = BYOProviderCatalog.load()
        if !harnesses.isEmpty {
            #expect(harnesses.count >= 15)
            #expect(harnesses.contains(where: { $0.id == "opencode" }))
            #expect(harnesses.contains(where: { $0.id == "pi" }))
            #expect(harnesses.contains(where: { $0.id == "hermes" }))
        }
        if !providers.isEmpty {
            #expect(providers.count >= 15)
            #expect(providers.contains(where: { $0.id == "ollama" }))
            #expect(providers.contains(where: { $0.id == "openrouter" }))
        }
    }
}
