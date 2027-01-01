// Tokens in a search field: chips before the text, one for each element of the app's collection.
#if canImport(UIKit)
import Foundation
import UIKit

/// The app's tokens without their type. The ids are part of the value, so that a change of them is one of the modifier.
struct _ApxSearchTokens {
  let ids: [AnyHashable]
  let views: () -> [AnyView]
  let keep: ([AnyHashable]) -> Void
  let add: (Any) -> Bool

  init<C: RandomAccessCollection & RangeReplaceableCollection, V: View>(_ tokens: Binding<C>, _ view: @escaping (C.Index) -> V) where C.Element: Identifiable {
    ids = tokens.wrappedValue.map { AnyHashable($0.id) }
    views = { tokens.wrappedValue.indices.map { AnyView(view($0)) } }
    keep = { left in let all = tokens.wrappedValue.filter { left.contains(AnyHashable($0.id)) }; if all.count != tokens.wrappedValue.count { tokens.wrappedValue = C(all) } }
    add = { new in
      guard let t = new as? C.Element else { return false }
      if !tokens.wrappedValue.contains(where: { $0.id == t.id }) { tokens.wrappedValue.append(t) }  // UNDOCUMENTED: one that is there is not added again
      return true
    }
  }
}
extension _ApxSearchTokens {
  /// What the field shows. A token has a text and a picture there, whatever the app's view is.
  func show(in f: UISearchTextField, _ cx: _ApxContext) {
    if f.tokens.map({ $0.representedObject as? AnyHashable }) == ids { return }
    f.tokens = zip(ids, views()).map { id, v in
      let tree = AnyView._apxNode(v, nil, cx)
      defer { tree.end() }
      let t = UISearchToken(icon: _apxPicture(tree) as? UIImage, text: _apxTitle(tree))
      t.representedObject = id
      return t
    }
  }
}

/// A suggestion that is tapped becomes a token, in place of the text typed so far.
struct _ApxTokenCompletionModifier<T: Identifiable>: ViewModifier {
  let token: T
  @Environment(\.completesSearch) private var completes
  func body(content: Content) -> some View { Button(action: { completes?.token(token) }) { content }.buttonStyle(_ApxSuggestionStyle()) }
}

extension View {
  nonisolated public func searchCompletion<T: Identifiable>(_ token: T) -> some View { modifier(_ApxTokenCompletionModifier(token: token)) }

  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: prompt, tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
  }
  @_disfavoredOverload public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View, S: StringProtocol>(text: Binding<String>, tokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: S, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: prompt, tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
  }
  @_disfavoredOverload public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View, S: StringProtocol>(text: Binding<String>, tokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: S, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection & MutableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, suggestedTokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: prompt, tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
      .searchSuggestions { ForEach(suggestedTokens.wrappedValue) { token($0).searchCompletion($0) } }
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection & MutableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, suggestedTokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
      .searchSuggestions { ForEach(suggestedTokens.wrappedValue) { token($0).searchCompletion($0) } }
  }
  @_disfavoredOverload public func searchable<C: RandomAccessCollection & RangeReplaceableCollection & MutableCollection, T: View, S: StringProtocol>(text: Binding<String>, tokens: Binding<C>, suggestedTokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: S, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
      .searchSuggestions { ForEach(suggestedTokens.wrappedValue) { token($0).searchCompletion($0) } }
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, suggestedTokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: prompt, tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
      .searchSuggestions { ForEach(suggestedTokens.wrappedValue) { token($0).searchCompletion($0) } }
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View>(text: Binding<String>, tokens: Binding<C>, suggestedTokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
      .searchSuggestions { ForEach(suggestedTokens.wrappedValue) { token($0).searchCompletion($0) } }
  }
  @_disfavoredOverload public func searchable<C: RandomAccessCollection & RangeReplaceableCollection, T: View, S: StringProtocol>(text: Binding<String>, tokens: Binding<C>, suggestedTokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: S, @ViewBuilder token: @escaping (C.Element) -> T) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(tokens) { token(tokens.wrappedValue[$0]) }))
      .searchSuggestions { ForEach(suggestedTokens.wrappedValue) { token($0).searchCompletion($0) } }
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection>(text: Binding<String>, editableTokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil, @ViewBuilder token: @escaping (Binding<C.Element>) -> some View) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: prompt, tokens: _ApxSearchTokens(editableTokens) { i in token(_apxElement(editableTokens, i)) }))
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection>(text: Binding<String>, editableTokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey, @ViewBuilder token: @escaping (Binding<C.Element>) -> some View) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(editableTokens) { i in token(_apxElement(editableTokens, i)) }))
  }
  @_disfavoredOverload public func searchable<C: RandomAccessCollection & RangeReplaceableCollection>(text: Binding<String>, editableTokens: Binding<C>, placement: SearchFieldPlacement = .automatic, prompt: some StringProtocol, @ViewBuilder token: @escaping (Binding<C.Element>) -> some View) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(editableTokens) { i in token(_apxElement(editableTokens, i)) }))
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection>(text: Binding<String>, editableTokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil, @ViewBuilder token: @escaping (Binding<C.Element>) -> some View) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: prompt, tokens: _ApxSearchTokens(editableTokens) { i in token(_apxElement(editableTokens, i)) }))
  }
  public func searchable<C: RandomAccessCollection & RangeReplaceableCollection>(text: Binding<String>, editableTokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey, @ViewBuilder token: @escaping (Binding<C.Element>) -> some View) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(editableTokens) { i in token(_apxElement(editableTokens, i)) }))
  }
  @_disfavoredOverload public func searchable<C: RandomAccessCollection & RangeReplaceableCollection>(text: Binding<String>, editableTokens: Binding<C>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: some StringProtocol, @ViewBuilder token: @escaping (Binding<C.Element>) -> some View) -> some View where C.Element: Identifiable {
    modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt), tokens: _ApxSearchTokens(editableTokens) { i in token(_apxElement(editableTokens, i)) }))
  }
}
/// The token at a place. An array may have been shortened by the time that its view asks.
private func _apxElement<C: RandomAccessCollection & RangeReplaceableCollection>(_ all: Binding<C>, _ i: C.Index) -> Binding<C.Element> {
  let kept = all.wrappedValue[i]
  return Binding(get: { all.wrappedValue.indices.contains(i) ? all.wrappedValue[i] : kept }, set: { new in
    if all.wrappedValue.indices.contains(i) { all.wrappedValue.replaceSubrange(i ... i, with: CollectionOfOne(new)) }
  })
}
#endif
