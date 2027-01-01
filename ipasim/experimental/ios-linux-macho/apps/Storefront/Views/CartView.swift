import SwiftUI

struct CartView: View {
    @Environment(Cart.self) private var cart
    @State private var isCheckingOut = false
    @State private var receipt: Order?
    let browse: () -> Void

    var body: some View {
        @Bindable var cart = cart
        NavigationStack {
            Group {
                if cart.lines.isEmpty {
                    ContentUnavailableView {
                        Label("Your Cart Is Empty", systemImage: "cart")
                    } actions: {
                        Button("Start Shopping", action: browse).buttonStyle(.bordered)
                    }
                } else {
                    List {
                        Section {
                            ForEach($cart.lines) { $line in CartRow(line: $line) }
                                .onDelete { cart.lines.remove(atOffsets: $0) }
                        }
                        Section("Coupon") {
                            TextField("Code", text: $cart.coupon).textInputAutocapitalization(.characters)
                        }
                        Section {
                            amount("Subtotal", cart.subtotal)
                            if cart.discount > 0 { amount("Discount", -cart.discount).foregroundStyle(.green) }
                            if cart.shipping == 0 { LabeledContent("Shipping", value: "Free") } else { amount("Shipping", cart.shipping) }
                            amount("Total", cart.total).bold()
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        Button("Check Out") { isCheckingOut = true }
                            .buttonStyle(.borderedProminent)
                            .padding()
                    }
                }
            }
            .navigationTitle("Cart")
            .toolbar { if !cart.lines.isEmpty { EditButton() } }
            .fullScreenCover(isPresented: $isCheckingOut) {
                CheckoutView { order in
                    receipt = order
                    cart.empty()
                }
            }
            .alert("Thank You", isPresented: Binding { receipt != nil } set: { if !$0 { receipt = nil } }, presenting: receipt) { _ in
                Button("OK") {}
            } message: { order in
                Text("Order \(order.id.formatted(.number.grouping(.never))) for \(order.name) comes to \(order.total, format: .currency(code: "EUR")).")
            }
        }
    }

    private func amount(_ title: LocalizedStringKey, _ value: Decimal) -> some View {
        LabeledContent(title, value: value, format: .currency(code: "EUR"))
    }
}

struct CartRow: View {
    @Binding var line: Cart.Line

    var body: some View {
        HStack {
            ProductImage(product: line.product).frame(width: 48)
            VStack(alignment: .leading) {
                Text(line.product.name)
                Text(line.total, format: .currency(code: "EUR")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Stepper("\(line.quantity)", value: $line.quantity, in: 1...line.product.stock)
                .fixedSize()
                .accessibilityLabel("Quantity of \(line.product.name)")
        }
    }
}

struct CheckoutView: View {
    enum Field { case name, email, postcode, note }

    @Environment(Cart.self) private var cart
    @Environment(\.dismiss) private var dismiss
    @State private var address = Address()
    @State private var showsProblems = false
    @State private var isPaying = false
    @State private var failure: PaymentError?
    @FocusState private var focus: Field?
    let done: (Order) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Contact") {
                    field("Name", text: $address.name, .name, problem: .name).textContentType(.name)
                    field("Email", text: $address.email, .email, problem: .email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                    field("Postcode", text: $address.postcode, .postcode, problem: .postcode)
                        .keyboardType(.numberPad)
                        .onChange(of: address.postcode) { _, new in
                            address.postcode = String(new.filter(\.isNumber).prefix(5))
                        }
                }
                Section {
                    Picker("Delivery", selection: $address.delivery) {
                        ForEach(Address.Delivery.allCases) { Text($0.rawValue) }
                    }
                    Toggle("It Is a Gift", isOn: $address.isGift.animation())
                    if address.isGift {
                        TextField("A few words", text: $address.note, axis: .vertical)
                            .lineLimit(2...4)
                            .focused($focus, equals: .note)
                    }
                } header: {
                    Text("Delivery")
                } footer: {
                    Text("Arrives in \(address.delivery.days.lowerBound) to \(address.delivery.days.upperBound) days.")
                }
                Section {
                    Toggle("I accept the terms", isOn: $address.acceptsTerms)
                    if showsProblems, address.problems.contains(.terms) { problemLabel(.terms) }
                }
                Section {
                    Button(action: pay) {
                        HStack {
                            Text("Pay \(cart.total, format: .currency(code: "EUR"))")
                            if isPaying { Spacer(); ProgressView() }
                        }
                    }
                }
            }
            .disabled(isPaying)
            .navigationTitle("Checkout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", role: .cancel) { dismiss() } }
            }
            .alert(isPresented: Binding { failure != nil } set: { _ in failure = nil }, error: failure) { _ in
                Button("Try Again") { focus = .email }
            } message: { error in
                Text(error.recoverySuggestion ?? "")
            }
        }
    }

    @ViewBuilder
    private func field(_ title: String, text: Binding<String>, _ field: Field, problem: Address.Problem) -> some View {
        TextField(title, text: text).focused($focus, equals: field)
        if showsProblems, address.problems.contains(problem) { problemLabel(problem) }
    }

    private func problemLabel(_ problem: Address.Problem) -> some View {
        Text(problem.localizedDescription).font(.footnote).foregroundStyle(.red)
    }

    private func pay() {
        withAnimation { showsProblems = true }
        if let first = address.problems.first {
            focus = switch first {
            case .name: .name
            case .email: .email
            case .postcode: .postcode
            case .terms: nil
            }
            return
        }
        isPaying = true
        focus = nil
        Task {
            defer { isPaying = false }
            do {
                let order = try await Order.place(total: cart.total, address: address)
                dismiss()
                done(order)
            } catch {
                failure = error as? PaymentError
            }
        }
    }
}
