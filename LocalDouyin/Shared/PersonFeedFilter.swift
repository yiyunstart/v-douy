import Combine
import Foundation

extension Notification.Name {
    static let personFeedFilterDidActivate = Notification.Name("personFeedFilterDidActivate")
}

/// 按人员筛选 Feed 播放列表（P1）。
@MainActor
final class PersonFeedFilter: ObservableObject {
    static let shared = PersonFeedFilter()

    @Published private(set) var personID: UUID?
    @Published private(set) var personName: String?

    var filterDidChange: AnyPublisher<Void, Never> {
        $personID.dropFirst().map { _ in () }.eraseToAnyPublisher()
    }

    private init() {}

    func apply(personID: UUID, personName: String) {
        self.personID = personID
        self.personName = personName
        NotificationCenter.default.post(name: .personFeedFilterDidActivate, object: nil)
    }

    func clear() {
        guard personID != nil else { return }
        personID = nil
        personName = nil
    }

    var isActive: Bool {
        personID != nil
    }
}
