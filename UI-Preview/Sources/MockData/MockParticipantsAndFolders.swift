import Foundation

enum MockParticipantsAndFolders {
    // MARK: - Fixed Folder IDs
    static let personalFolderID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    static let productFolderID = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
    static let engineeringFolderID = UUID(uuidString: "10000000-0000-0000-0000-000000000003")!
    static let interviewsFolderID = UUID(uuidString: "10000000-0000-0000-0000-000000000004")!
    static let researchFolderID = UUID(uuidString: "10000000-0000-0000-0000-000000000005")!
    static let clientsFolderID = UUID(uuidString: "10000000-0000-0000-0000-000000000006")!

    static func defaultFolders() -> [FolderItem] {
        [
            FolderItem(id: productFolderID, name: "Product", symbol: "square.stack.3d.up", colorIndex: 0),
            FolderItem(id: engineeringFolderID, name: "Engineering", symbol: "cpu", colorIndex: 1),
            FolderItem(id: researchFolderID, name: "Research", symbol: "book.pages", colorIndex: 5),
            FolderItem(id: interviewsFolderID, name: "Interviews", symbol: "person.wave.2", colorIndex: 3),
            FolderItem(id: clientsFolderID, name: "Clients", symbol: "briefcase", colorIndex: 2),
            FolderItem(id: personalFolderID, name: "Personal", symbol: "leaf", colorIndex: 4)
        ]
    }

    // MARK: - Fictional Participants (18 realistic colleagues, candidates, and customers)
    static let you = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!,
                                 name: "Aarav Mehta", role: "Product & Engineering Lead", initials: "AM", colorIndex: 0, isLocalUser: true)
    static let sarah = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000002")!,
                                   name: "Sarah Chen", role: "Staff Design Lead", initials: "SC", colorIndex: 1, isLocalUser: false)
    static let dev = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000003")!,
                                 name: "Devika Nair", role: "Audio Systems Engineer", initials: "DN", colorIndex: 2, isLocalUser: false)
    static let rohan = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000004")!,
                                   name: "Rohan Kulkarni", role: "ML Inference Engineer", initials: "RK", colorIndex: 3, isLocalUser: false)
    static let elena = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000005")!,
                                   name: "Elena Morales", role: "Engineering Manager", initials: "EM", colorIndex: 4, isLocalUser: false)
    static let marcus = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000006")!,
                                    name: "Marcus Reid", role: "macOS Platform Architect", initials: "MR", colorIndex: 5, isLocalUser: false)
    static let priya = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000007")!,
                                   name: "Priya Sharma", role: "Product Researcher", initials: "PS", colorIndex: 2, isLocalUser: false)
    static let kabir = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000008")!,
                                   name: "Kabir Verma", role: "Frontend Engineer", initials: "KV", colorIndex: 1, isLocalUser: false)
    static let hannah = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000009")!,
                                    name: "Hannah Lindqvist", role: "VP Product, Northstar Labs", initials: "HL", colorIndex: 3, isLocalUser: false)
    static let daniel = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000010")!,
                                    name: "Daniel Okafor", role: "Security Lead, Northstar Labs", initials: "DO", colorIndex: 5, isLocalUser: false)
    static let ananya = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000011")!,
                                    name: "Ananya Iyer", role: "Senior SwiftUI Candidate", initials: "AI", colorIndex: 4, isLocalUser: false)
    static let lucas = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000012")!,
                                   name: "Lucas Weber", role: "Open-Source Maintainer", initials: "LW", colorIndex: 1, isLocalUser: false)
    static let neha = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000013")!,
                                  name: "Neha Gupta", role: "Growth & Community", initials: "NG", colorIndex: 2, isLocalUser: false)
    static let tom = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000014")!,
                                 name: "Tom Gallagher", role: "Legal & Licensing Advisor", initials: "TG", colorIndex: 5, isLocalUser: false)
    static let meera = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000015")!,
                                   name: "Meera Krishnan", role: "Founder, Verve Health", initials: "MK", colorIndex: 3, isLocalUser: false)
    static let siddharth = Participant(id: UUID(uuidString: "20000000-0000-0000-0000-000000000016")!,
                                       name: "Siddharth Rao", role: "QA & Reliability Lead", initials: "SR", colorIndex: 4, isLocalUser: false)
}
