import Foundation

@MainActor func testAgents() async throws {
    try await withMac(tools: []) { mac in
        let model = await mac.model()
        check(model.agents.isEmpty && model.model == nil, "agents: none shown when none are installed")
        await model.sortNow()?.value
        check(model.message?.contains("Install") == true, "agents: says what to install")
    }

    try await withMac(tools: ["claude", "codex"]) { mac in
        let model = await mac.model()
        check(model.agents.map(\.id) == ["Claude Code", "Codex"], "agents: both shown when both are installed")
        check(model.agents[0].models.map(\.name) == ["Opus 5.6", "Sonnet 5.6", "Haiku 4.5"], "models: come from Claude Code")
        check(model.agents[1].models.map(\.name) == ["GPT-6.3-Astra", "GPT-6.2-Sol", "GPT-6.1 Terra"], "models: come from Codex, without hidden ones")
        check(model.model?.name == "Sonnet 5.6" && model.effort == "low", "models: Sonnet on its lowest effort by default")

        try mac.write("Desktop/a.txt", "topic: Travel")
        await model.sortNow()?.value
        let claude = mac.calls.last
        check(claude?.value("--model") == "sonnet" && claude?.value("--effort") == "low", "claude: gets the model and effort")
        check(claude?.arguments.contains("--restricted") == true && claude?.value("--tools") == "Read,Glob,Grep", "claude: can only read, and only in its folder")
        check(mac.has("Documents/Assort/Travel/a.txt"), "claude: its answer is used")

        model.choose(model.agents[1].models[1], from: model.agents[1])
        check(model.effort == "low", "codex: lowest effort, whatever order they're listed in")
        model.settings.effort = "high"
        try mac.write("Desktop/b.txt", "topic: Travel")
        await model.sortNow()?.value
        let codex = mac.calls.last
        check(codex?.value("--model") == "gpt-6.2-sol" && codex?.value("--effort") == "high", "codex: gets the model and effort")
        check(codex?.arguments.contains { $0.hasPrefix("permissions.assort.filesystem=") && $0.contains(codex!.folder) && !$0.contains("write") } == true
              && codex?.arguments.contains("--ignore-user-config") == true, "codex: can only read, and only in its folder")
        check(mac.has("Documents/Assort/Travel/b.txt"), "codex: its answer is used")

        let next = await mac.model()
        check(next.agent?.id == "Codex" && next.model?.name == "GPT-6.2-Sol" && next.effort == "high", "models: your choice is remembered")
        check(Codex().standard(next.agents[1].models)?.name == "GPT-6.1 Terra" && Codex().standard([AgentModel(id: "new", name: "New")])?.id == "new", "models: Terra for Codex by default, or whatever there is")

        // Codex can't open PDFs or iPhone photos by itself, so it must be given what's in them.
        try mac.writePicture("Desktop/Beach photo.png")
        try mac.writePDF("Desktop/Lease agreement.pdf", "Lease for 12 Oak Street, signed by both parties, starting on the first of January 2027 for one year")
        try mac.writePDF("Desktop/Scanned letter.pdf", "")
        await next.sortNow()?.value
        let rich = mac.calls.last
        let pictures = rich?.arguments.filter { $0.hasPrefix("--image=") } ?? []
        check(rich?.request.contains("Lease for 12 Oak Street") == true, "codex: gets the text of a PDF")
        check(pictures.count == 2 && rich?.seen["./previews"]?.count == 2, "codex: gets pictures of photos and scans, but not of files with text")
        check(rich?.request.contains(#""pictureNumber":2"#) == true, "codex: is told which picture is which")
        try FileManager.default.removeItem(at: mac.bin.appendingPathComponent("codex"))
        await next.findAgents()
        check(next.agents.map(\.id) == ["Claude Code"] && next.model?.name == "Sonnet 5.6", "agents: falls back when one is uninstalled")
    }

    for tool in ["claude", "codex"] {
        try await withMac(tools: [tool]) { mac in
            let model = await mac.model()
            try mac.write("Desktop/a.txt", "topic: Travel")
            for (fault, expected) in [("limit", "usage limit"), ("error", "Something broke"), ("garbage", "couldn't sort")] {
                try mac.fault(fault)
                await model.sortNow()?.value
                check(model.message?.contains(expected) == true && mac.has("Desktop/a.txt"), "\(tool): \(fault) is reported, and files stay put")
            }
            try mac.fault("models")
            let other = await mac.model()
            check(other.agents.first?.problem != nil, "\(tool): says so if it lists no models")
        }
    }

    try await withMac { mac in
        let slow = Command(tool: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeLimit: 0.3)
        do { _ = try await slow.run(); check(false, "command: stopped at the time limit") } catch { check(error is Command.Failure, "command: stopped at the time limit") }
        let big = String(repeating: "x", count: 3_000_000)
        let echo = try await Command(tool: URL(fileURLWithPath: "/bin/cat"), input: big).run()
        check(echo.output.count == big.count, "command: copes with a lot of input and output")

        let script = try mac.write("bin/real.sh", "#!/bin/sh\necho $0")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let link = mac.bin.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: script)
        let name = try await Command(tool: link).run()
        check(String(decoding: name.output, as: UTF8.self).hasSuffix("/real.sh\n"), "command: runs the tool itself, not a link to it")

        let model = await mac.model()
        try mac.write("Desktop/a.txt", "topic: Travel")
        try mac.fault("slow")
        let run = model.sortNow(), started = Date()
        while mac.calls.isEmpty, Date().timeIntervalSince(started) < 10 { try await Task.sleep(for: .milliseconds(20)) }
        check(model.isWorking && model.sortNow() == nil, "stop: only one run at a time")
        let folder = mac.calls.last?.folder ?? ""
        check(FileManager.default.fileExists(atPath: folder), "stop: working in a temporary folder")
        model.cancel()
        await run?.value
        check(Date().timeIntervalSince(started) < 15 && !model.isWorking && model.message == nil && mac.has("Desktop/a.txt"), "stop: ends the agent, quietly")
        check(!FileManager.default.fileExists(atPath: folder), "stop: removes the temporary folder")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let parent = URL(fileURLWithPath: folder).deletingLastPathComponent()
        let inUse = parent.appendingPathComponent("io.kern.assort-run-\(getppid())-test"), dead = parent.appendingPathComponent("io.kern.assort-run-99999999-test")
        for url in [inUse, dead] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        Workspace.removeLeftovers()
        check(![folder, dead.path].contains(where: FileManager.default.fileExists), "stop: clears up after a crash")
        check(FileManager.default.fileExists(atPath: inUse.path), "stop: leaves folders another copy is using")
        try FileManager.default.removeItem(at: inUse)
    }
}
