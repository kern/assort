import Foundation

@MainActor func testPolicy() async {
    check(["a.pdf", "Screenshot 1.png", "notes"].allSatisfy(Policy.isSortable), "files: sorts ordinary ones")
    check(![".DS_Store", "movie.mp4.crdownload", "a.part", "b.download"].contains(where: Policy.isSortable), "files: skips hidden and unfinished ones")
    check(!["server.pem", "Vault.kdbx", "id_rsa", ".env.local", "AuthKey.P8", "backup.gpg"].contains(where: Policy.isSortable), "files: skips keys and passwords")

    check(["Screenshot 2026-12-29 at 9.14.02 PM.png", "Screen Shot 2020-01-01 at 10.00.00.png", "IMG_4412.HEIC", "doc_0041.pdf", "scan3.pdf", "untitled.txt",
           "document (3).pdf", "3f2504e0-4f89-11d3-9a0c-0305e82c3301.pdf", "20261229.pdf", "dl_882.pdf", "Untitled document.docx"].allSatisfy(Policy.isPoorName), "names: spots ones that say nothing")
    check(!["Lease agreement.pdf", "W-2 Acme 2026.pdf", "Scanner manual.pdf", "Documentary notes.txt", "Photosynthesis.pdf", "Newsletter.pdf"].contains(where: Policy.isPoorName), "names: leaves good ones alone")
    check(Policy.fileName("Lisbon flight.pdf", for: "doc_1.pdf", renames: true) == "Lisbon flight.pdf", "names: takes the better one")
    check(Policy.fileName("Lisbon flight.exe", for: "doc_1.pdf", renames: true) == "Lisbon flight.exe.pdf", "names: never change the file type")
    check(Policy.fileName("Other.pdf", for: "Lease.pdf", renames: true) == "Lease.pdf" && Policy.fileName("Lisbon.pdf", for: "doc_1.pdf", renames: false) == "doc_1.pdf",
          "names: kept if they're good, or if you turn renaming off")
    check(Policy.fileName("../../evil", for: "doc_1.pdf", renames: true) == "evil.pdf", "names: can't leave the folder")

    check(Policy.topic("taxes 2026", existing: ["Taxes 2026"]) == "Taxes 2026", "topics: match whatever the capitals")
    check(Policy.topic(" ../Travel/Lisbon ", existing: []).map { !$0.contains("/") && !$0.hasPrefix(".") } == true, "topics: can't leave the topics folder")
    check(["", "  ", "..", "/", "\n"].allSatisfy { Policy.topic($0, existing: []) == nil }, "topics: rejects empty names")

    let now = Date(), day = 86_400.0
    check(Policy.isDue(last: nil, interval: day, now: now) && Policy.isDue(last: now.addingTimeInterval(-day), interval: day, now: now), "schedule: due at first, then a day later")
    check(!Policy.isDue(last: now.addingTimeInterval(-day + 60), interval: day, now: now), "schedule: not before")
    check(Policy.isDue(last: now.addingTimeInterval(day), interval: day, now: now), "schedule: survives the clock being set back")
    check(Span(amount: 1, unit: .days).seconds == day && Span(amount: 24, unit: .hours).seconds == day, "schedule: units add up")
}
