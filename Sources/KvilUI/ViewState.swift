import SwiftUI

/// Use `@ViewState` in place of `@State`. In the macOS 27 SDK `@State` is a macro whose plugin ships
/// only with Xcode. The alias selects the property wrapper, which Command Line Tools can compile.
public typealias ViewState<Value> = State<Value>
