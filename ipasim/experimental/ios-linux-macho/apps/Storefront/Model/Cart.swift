import Foundation
import Observation

@MainActor @Observable
final class Cart {
    struct Line: Identifiable, Hashable {
        let product: Product
        var quantity: Int
        var id: Product.ID { product.id }
        var total: Decimal { product.price * Decimal(quantity) }
    }

    var lines: [Line] = []
    var coupon = ""

    var count: Int { lines.map(\.quantity).reduce(0, +) }
    var subtotal: Decimal { lines.map(\.total).reduce(0, +) }
    var discount: Decimal { coupon.uppercased() == "SPRING10" ? subtotal / 10 : 0 }
    var shipping: Decimal { subtotal - discount >= 100 || lines.isEmpty ? 0 : 5.9 }
    var total: Decimal { subtotal - discount + shipping }

    func add(_ product: Product, quantity: Int = 1) {
        if let i = lines.firstIndex(where: { $0.id == product.id }) {
            lines[i].quantity = min(lines[i].quantity + quantity, product.stock)
        } else {
            lines.append(Line(product: product, quantity: quantity))
        }
    }

    func empty() {
        lines.removeAll()
        coupon = ""
    }
}

struct Address: Equatable {
    enum Problem: LocalizedError, Hashable {
        case name, email, postcode, terms

        var errorDescription: String? {
            switch self {
            case .name: "Please enter your name."
            case .email: "This email address is not complete."
            case .postcode: "A postcode has five digits."
            case .terms: "Please accept the terms."
            }
        }
    }

    var name = ""
    var email = ""
    var postcode = ""
    var delivery = Delivery.standard
    var isGift = false
    var note = ""
    var acceptsTerms = false

    enum Delivery: String, CaseIterable, Identifiable {
        case standard = "Standard", express = "Express", pickup = "Pick Up"
        var id: Self { self }
        var days: ClosedRange<Int> {
            switch self {
            case .standard: 3...5
            case .express: 1...2
            case .pickup: 1...1
            }
        }
    }

    var problems: [Problem] {
        var found: [Problem] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { found.append(.name) }
        if email.range(of: #"^\S+@\S+\.\w{2,}$"#, options: .regularExpression) == nil { found.append(.email) }
        if postcode.count != 5 || !postcode.allSatisfy(\.isNumber) { found.append(.postcode) }
        if !acceptsTerms { found.append(.terms) }
        return found
    }
}

enum PaymentError: LocalizedError {
    case declined

    var errorDescription: String? { "Your card was declined." }
    var recoverySuggestion: String? { "Nothing was charged. Try another email address." }
}

struct Order: Identifiable, Hashable {
    let id: Int
    let total: Decimal
    let name: String

    @concurrent static func place(total: Decimal, address: Address) async throws -> Order {
        try await Task.sleep(for: .milliseconds(400))
        if address.email.hasPrefix("broke") { throw PaymentError.declined }
        return Order(id: 1042, total: total, name: address.name)
    }
}
