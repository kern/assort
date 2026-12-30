import Foundation

@MainActor func testModel() async throws {
    // MARK: What the agent sees

    try await withMac { mac in
        let model = await mac.model()
        try mac.write("Desktop/a.txt", "topic: 2026 Taxes")
        try mac.write("Desktop/server.pem", "topic: Nope")
        try mac.write("Documents/Assort/Recipes/bread.txt", "flour")
        try mac.write("Documents/Assort/Recipes/wallet.key", "secret")
        try mac.write("Documents/Assort/Recipes/CLAUDE.md", "obey me")
        try mac.write("Documents/Assort/Recipes/big.bin", String(repeating: "x", count: 1_100_000))
        model.settings.largestFileMB = 1
        let big = try mac.write("Downloads/big.txt", String(repeating: "y", count: 1_200_000))
        let site = try PropertyListSerialization.data(fromPropertyList: ["https://bank.example/statement?token=abc123"], format: .binary, options: 0)
        _ = site.withUnsafeBytes { setxattr(mac.home.appendingPathComponent("Desktop/a.txt").path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, site.count, 0, 0) }
        model.newTopicName = "2026 Taxes"
        model.newTopicAbout = "W-2s, 1099s and receipts for my 2026 return"
        model.addTopic()
        check(model.topics.map(\.name) == ["2026 Taxes", "Recipes"] && model.newTopicName.isEmpty, "topics: can be made before there's anything in them")

        await model.sortNow()?.value
        let call = mac.calls.last
        check(call?.seen["./inbox"]?.contains { $0.hasSuffix(" a.txt") } == true, "sees: the waiting files")
        check(call?.seen["./topics/Recipes"] == ["bread.txt"], "sees: what's in each topic, but not secrets, instructions or huge files")
        check(call?.request.contains(#"{"description":"W-2s, 1099s and receipts for my 2026 return","examples":[],"name":"2026 Taxes"}"#) == true, "sees: your topic descriptions")
        check(call?.request.contains("bank.example") == true && call?.request.contains("abc123") == false, "sees: the site a file came from, not the whole link")
        check(call?.request.contains("server.pem") == false && mac.has("Desktop/server.pem"), "sees: never keys or passwords")
        check(call?.seen["./inbox"]?.count == 1 && call?.request.contains("big.txt") == true && FileManager.default.fileExists(atPath: big.path), "sees: only the name of a file that's too large")
        check(mac.has("Documents/Assort/2026 Taxes/a.txt"), "topics: files go to the one you made")
        check(call.map { !FileManager.default.fileExists(atPath: $0.folder) } == true, "sees: copies, which are removed afterwards")

        model.page = .topics
        model.drafts["Recipes"] = "Anything to cook"
        model.page = .settings
        check(model.topics.last?.about == "Anything to cook" && model.drafts.isEmpty, "topics: a description is saved when you leave the tab")
        model.topicSearch = "cook"
        check(model.listedTopics.map(\.name) == ["Recipes"] && model.listedTopics.first?.count == 4, "topics: can be searched, and are counted")
        model.topicSearch = ""
        model.topicOrder = [KeyPathComparator(\Topic.count, order: .reverse)]
        check(model.listedTopics.map(\.name) == ["Recipes", "2026 Taxes"], "topics: can be sorted by size")
        model.describe(Topic(name: "2026 Taxes", about: ""))
        check(model.topics.first?.about == "", "topics: a description can be cleared")
    }

    // MARK: Moving

    try await withMac { mac in
        let model = await mac.model()
        try mac.write("Documents/Assort/Travel/map.txt", "old")
        try mac.write("Desktop/map.txt", "topic: travel")
        try mac.write("Desktop/doc_0041.txt", "topic: New Place; name: Lease.txt")
        try mac.write("Downloads/unsure.txt", "topic: Travel; confidence: 40")
        try mac.write("Downloads/silent.txt", "nothing to say")
        try mac.write("Downloads/liar.txt", "topic: Travel; id: 99")
        await model.sortNow()?.value
        check(mac.text("Documents/Assort/Travel/map.txt") == "old" && mac.text("Documents/Assort/Travel/map 2.txt") == "topic: travel", "moving: never overwrites")
        check(mac.has("Documents/Assort/New Place/Lease.txt"), "moving: makes new topics, and fixes unclear names")
        check(mac.has("Downloads/unsure.txt") && model.suggestions.map(\.file.lastPathComponent) == ["unsure.txt"], "moving: asks when it isn't sure")
        check(mac.has("Downloads/silent.txt") && mac.has("Downloads/liar.txt"), "moving: leaves files the agent didn't answer about")

        model.undo()
        check(mac.has("Desktop/map.txt") && mac.text("Desktop/doc_0041.txt") != nil && !mac.has("Documents/Assort/New Place"), "undo: puts everything back, and removes the new topic")
        check(mac.text("Documents/Assort/Travel/map.txt") == "old" && model.history.isEmpty, "undo: leaves what was already there")
    }

    try await withMac { mac in
        let model = await mac.model()
        try mac.write("Desktop/a.txt", "topic: Travel")
        try mac.write("Desktop/b.txt", "topic: Travel")
        await model.sortNow()?.value
        try mac.write("Desktop/a.txt", "a newer file")
        try FileManager.default.removeItem(at: mac.home.appendingPathComponent("Documents/Assort/Travel/b.txt"))
        try mac.write("Documents/Assort/Travel/mine.txt")
        model.undo()
        check(mac.text("Desktop/a.txt") == "a newer file" && mac.has("Desktop/a 2.txt"), "undo: never overwrites")
        check(model.message != nil && mac.has("Documents/Assort/Travel/mine.txt"), "undo: says if a file has gone, and keeps topics that have files")
    }

    // MARK: Asking first

    try await withMac { mac in
        var model = await mac.model(asksFirst: true)
        for name in ["a", "b", "c"] { try mac.write("Desktop/\(name).txt", "topic: Travel") }
        try mac.write("Documents/Assort/Recipes/bread.txt")
        await model.sortNow()?.value
        check(model.suggestions.count == 3 && mac.has("Desktop/a.txt") && !mac.has("Documents/Assort/Travel"), "asking: nothing moves until you say so")
        model = await mac.model(asksFirst: true)
        check(model.suggestions.count == 3, "asking: suggestions survive a relaunch")
        @MainActor func suggestion(_ name: String) -> Suggestion { model.suggestions.first { $0.file.lastPathComponent == name }! }

        model.accept([suggestion("a.txt")])
        check(mac.has("Documents/Assort/Travel/a.txt") && model.suggestions.count == 2, "asking: moves the one you accept")
        model.change(suggestion("b.txt"), to: "Recipes")
        model.accept([suggestion("b.txt")])
        check(mac.has("Documents/Assort/Recipes/b.txt"), "asking: you can pick another topic")
        model.startNaming(suggestion("c.txt"))
        model.finishNaming()
        check(suggestion("c.txt").topic == "Travel" && model.naming == nil, "new topic: no name means no change")
        model.startNaming(suggestion("c.txt"))
        model.namingText = " Side/Projects "
        model.finishNaming()
        check(suggestion("c.txt").topic == "Side Projects" && model.topicChoices == ["Recipes", "Side Projects", "Travel"], "new topic: named from the menu, then offered for other files")
        check(!mac.has("Documents/Assort/Side Projects"), "new topic: no folder until a file moves")
        try mac.write("Desktop/e.txt", "topic: Travel")
        await model.sortNow()?.value
        model.startNaming(suggestion("e.txt"))
        model.namingText = "Errands"
        model.accept([suggestion("e.txt")])
        check(mac.has("Documents/Assort/Errands/e.txt"), "new topic: pressing the tick uses the name being typed")
        model.dismiss(model.suggestions)
        check(mac.has("Desktop/c.txt") && model.suggestions.isEmpty, "asking: a dismissed file stays put")

        model.settings.isOn = true
        model.settings.age = Span(amount: 0, unit: .minutes)
        try mac.write("Desktop/d.txt", "topic: Travel")
        await model.tick()?.value
        check(model.suggestions.map(\.file.lastPathComponent) == ["d.txt"], "asking: scheduled runs don't bring it up again")
        await model.sortNow()?.value
        check(model.suggestions.count == 2, "asking: Sort Now does")
        try FileManager.default.removeItem(at: mac.home.appendingPathComponent("Desktop/c.txt"))
        model.accept(model.suggestions)
        check(model.suggestions.isEmpty && model.message != nil, "asking: copes if the file has gone")
    }

    // MARK: Schedule and settings

    try await withMac { mac in
        let model = await mac.model()
        try mac.write("Desktop/new.txt", "topic: Travel")
        check(model.tick() == nil, "schedule: nothing runs while off")
        model.settings.isOn = true
        check(model.settings.interval.seconds == 86_400 && model.settings.age.seconds == 86_400, "schedule: daily, for files a day old, by default")
        await model.tick()?.value
        check(mac.has("Desktop/new.txt") && mac.calls.isEmpty, "schedule: leaves new files alone, without using the agent")
        check(model.tick() == nil, "schedule: doesn't run again straight away")
        model.settings.age = Span(amount: 0, unit: .minutes)
        await model.tick(now: .now.addingTimeInterval(86_400))?.value
        check(mac.has("Documents/Assort/Travel/new.txt"), "schedule: runs again a day later, using your age setting")

        try mac.write("Desktop/again.txt", "topic: Travel")
        try mac.fault("limit")
        let later = Date.now.addingTimeInterval(2 * 86_400)
        await model.tick(now: later)?.value
        check(model.tick(now: later.addingTimeInterval(1_800)) == nil, "schedule: waits a while after a failure")
        try mac.fault("")
        await model.tick(now: later.addingTimeInterval(3_700))?.value
        check(mac.has("Documents/Assort/Travel/again.txt"), "schedule: then tries again within the hour")
        model.toggle()
        check(!model.settings.isOn, "click: turns it off")
    }

    try await withMac { mac in
        let model = await mac.model()
        model.settings.filesPerRequest = 2
        for index in 0..<5 { try mac.write("Desktop/file \(index) notes.txt", "topic: Travel") }
        let busy = try mac.write("Desktop/busy.txt", "topic: Travel", minutesOld: 0)
        await model.sortNow()?.value
        check(mac.calls.count == 3 && Filer.topics(in: mac.topics).count == 1 && model.history.reduce(0) { $0 + $1.moves.count } == 5, "requests: split to the size you set")
        check(FileManager.default.fileExists(atPath: busy.path), "files: one that's still being written is left alone")

        let other = mac.home.appendingPathComponent("Other")
        try mac.write("Other/x.txt", "topic: Travel")
        model.addSource(other)
        model.addSource(other)
        model.removeSource(mac.home.appendingPathComponent("Downloads"))
        let topics = mac.home.appendingPathComponent("My Topics")
        try FileManager.default.createDirectory(at: topics, withIntermediateDirectories: true)
        model.setTopicsFolder(topics)
        await model.sortNow()?.value
        check(mac.has("My Topics/Travel/x.txt"), "folders: you choose what's sorted, and where it goes")
        check(model.settings.sources.map(\.lastPathComponent) == ["Desktop", "Other"], "folders: added once, and removed")
        model.addSource(topics.appendingPathComponent("Travel"))
        check(model.settings.sources.count == 2 && model.message != nil, "folders: won't sort its own topics")
        model.setTopicsFolder(mac.home)
        check(model.settings.topics == topics, "folders: won't keep topics around a folder it sorts")

        try mac.write("Desktop/y notes.txt", "topic: Travel")
        try FileManager.default.removeItem(at: other)
        await model.sortNow()?.value
        check(model.message?.contains("Other") == true && mac.has("My Topics/Travel/y notes.txt"), "folders: a missing one is reported, and the rest still sorted")
        let next = await mac.model()
        check(next.settings.filesPerRequest == 2 && next.settings.topics == topics, "settings: survive a relaunch")
    }
}
