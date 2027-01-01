// Notifications as values with a type, and the actor they are posted on: swift-foundation's proposal 0011.

@available(macOS 26, iOS 26, tvOS 26, watchOS 26, *)
extension NotificationCenter {
    public protocol MainActorMessage: SendableMetatype {
        associatedtype Subject
        static var name: Notification.Name { get }
        @MainActor static func makeMessage(_ notification: Notification) -> Self?
        @MainActor static func makeNotification(_ message: Self) -> Notification
    }
    public protocol AsyncMessage: Sendable {
        associatedtype Subject
        static var name: Notification.Name { get }
        static func makeMessage(_ notification: Notification) -> Self?
        static func makeNotification(_ message: Self) -> Notification
    }
    public protocol MessageIdentifier { associatedtype MessageType }
    public struct BaseMessageIdentifier<MessageType>: MessageIdentifier, Sendable { public init() {} }

    /// Observes until it is given to removeObserver, or nobody has it any more.
    public struct ObservationToken: Hashable, Sendable {
        fileprivate final class Observation: @unchecked Sendable {
            let center: NotificationCenter
            private var token: (any NSObjectProtocol)?
            private let lock = NSLock()
            init(_ center: NotificationCenter, _ token: any NSObjectProtocol) { self.center = center; self.token = token }
            func end() {
                let token = lock.withLock { defer { self.token = nil }; return self.token }
                if let token { center.removeObserver(token) }
            }
            deinit { end() }
        }
        fileprivate let observation: Observation
        public static func == (a: Self, b: Self) -> Bool { a.observation === b.observation }
        public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(observation)) }
    }
    public func removeObserver(_ token: ObservationToken) { token.observation.end() }

    /// Where a message that was posted as such is kept in its notification, so that it arrives as it was sent.
    private static let key = "NSNotificationCenterMessage"

    private func observe(_ name: Notification.Name, _ subject: AnyObject?, _ body: @escaping @Sendable (Notification) -> Void) -> ObservationToken {
        ObservationToken(observation: .init(self, addObserver(forName: name, object: subject, queue: nil, using: body)))
    }
    private func onMain<Message: MainActorMessage>(_ subject: AnyObject?, _ observer: @escaping @MainActor (Message) -> Void) -> ObservationToken {
        observe(Message.name, subject) { notification in
            nonisolated(unsafe) let notification = notification
            @Sendable @MainActor func deliver() {
                if let m = notification.userInfo?[Self.key] as? Message ?? Message.makeMessage(notification) { observer(m) }
            }
            if Thread.isMainThread { MainActor.assumeIsolated { deliver() } } else { DispatchQueue.main.async { MainActor.assumeIsolated { deliver() } } }
        }
    }
    private func async<Message: AsyncMessage>(_ subject: AnyObject?, _ observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken {
        // One after another, in the order of the posts.
        let (stream, sender) = AsyncStream.makeStream(of: Message.self)
        let work = Task { for await m in stream { await observer(m) } }
        _ = work
        return observe(Message.name, subject) { notification in
            if let m = notification.userInfo?[Self.key] as? Message ?? Message.makeMessage(notification) { sender.yield(m) }
        }
    }

    public func addObserver<Identifier: MessageIdentifier, Message: MainActorMessage>(of subject: Message.Subject, for identifier: Identifier, using observer: @escaping @MainActor (Message) -> Void) -> ObservationToken where Identifier.MessageType == Message, Message.Subject: AnyObject { onMain(subject, observer) }
    public func addObserver<Identifier: MessageIdentifier, Message: MainActorMessage>(of subject: Message.Subject.Type, for identifier: Identifier, using observer: @escaping @MainActor (Message) -> Void) -> ObservationToken where Identifier.MessageType == Message { onMain(nil, observer) }
    public func addObserver<Message: MainActorMessage>(of subject: Message.Subject? = nil, for messageType: Message.Type, using observer: @escaping @MainActor (Message) -> Void) -> ObservationToken where Message.Subject: AnyObject { onMain(subject, observer) }
    public func addObserver<Identifier: MessageIdentifier, Message: AsyncMessage>(of subject: Message.Subject, for identifier: Identifier, using observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken where Identifier.MessageType == Message, Message.Subject: AnyObject { async(subject, observer) }
    public func addObserver<Identifier: MessageIdentifier, Message: AsyncMessage>(of subject: Message.Subject.Type, for identifier: Identifier, using observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken where Identifier.MessageType == Message { async(nil, observer) }
    public func addObserver<Message: AsyncMessage>(of subject: Message.Subject? = nil, for messageType: Message.Type, using observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken where Message.Subject: AnyObject { async(subject, observer) }

    private func send(_ notification: Notification, _ message: Any, _ name: Notification.Name, _ subject: AnyObject?) {
        var n = notification
        n.name = name
        if let subject { n.object = subject }
        n.userInfo = (n.userInfo ?? [:]).merging([Self.key: message]) { a, _ in a }
        post(n)
    }
    @MainActor public func post<Message: MainActorMessage>(_ message: Message, subject: Message.Subject) where Message.Subject: AnyObject { send(Message.makeNotification(message), message, Message.name, subject) }
    @MainActor public func post<Message: MainActorMessage>(_ message: Message, subject: Message.Subject.Type = Message.Subject.self) { send(Message.makeNotification(message), message, Message.name, nil) }
    public func post<Message: AsyncMessage>(_ message: Message, subject: Message.Subject) where Message.Subject: AnyObject { send(Message.makeNotification(message), message, Message.name, subject) }
    public func post<Message: AsyncMessage>(_ message: Message, subject: Message.Subject.Type = Message.Subject.self) { send(Message.makeNotification(message), message, Message.name, nil) }

    private func stream<Message: AsyncMessage>(_ subject: AnyObject?, _ limit: Int) -> AsyncStream<Message> {
        AsyncStream(bufferingPolicy: .bufferingNewest(limit)) { sender in
            let token = observe(Message.name, subject) { notification in
                if let m = notification.userInfo?[Self.key] as? Message ?? Message.makeMessage(notification) { sender.yield(m) }
            }
            sender.onTermination = { _ in token.observation.end() }
        }
    }
    public func messages<Identifier: MessageIdentifier, Message: AsyncMessage>(of subject: Message.Subject, for identifier: Identifier, bufferSize limit: Int = 10) -> some AsyncSequence<Message, Never> where Identifier.MessageType == Message, Message.Subject: AnyObject { stream(subject, limit) as AsyncStream<Message> }
    public func messages<Identifier: MessageIdentifier, Message: AsyncMessage>(of subject: Message.Subject.Type, for identifier: Identifier, bufferSize limit: Int = 10) -> some AsyncSequence<Message, Never> where Identifier.MessageType == Message { stream(nil, limit) as AsyncStream<Message> }
    public func messages<Message: AsyncMessage>(of subject: Message.Subject? = nil, for messageType: Message.Type, bufferSize limit: Int = 10) -> some AsyncSequence<Message, Never> where Message.Subject: AnyObject { stream(subject, limit) as AsyncStream<Message> }
}

@available(macOS 26, iOS 26, tvOS 26, watchOS 26, *)
extension NotificationCenter.MainActorMessage {
    @MainActor public static func makeMessage(_ notification: Notification) -> Self? { nil }
    @MainActor public static func makeNotification(_ message: Self) -> Notification { Notification(name: name) }
}
@available(macOS 26, iOS 26, tvOS 26, watchOS 26, *)
extension NotificationCenter.AsyncMessage {
    public static func makeMessage(_ notification: Notification) -> Self? { nil }
    public static func makeNotification(_ message: Self) -> Notification { Notification(name: name) }
}
