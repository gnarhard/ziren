import SwiftUI
import Testing
import UIKit
@testable import Ziren

@Suite @MainActor struct ThemeTests {
    /// Every bundled face is registered under the PostScript name Theme asks for.
    @Test func fontsAreRegistered() {
        for name in ["CormorantGaramond-SemiBold", "CormorantGaramond-Bold",
                     "Manrope-Regular", "Manrope-Medium", "Manrope-SemiBold", "Manrope-Bold", "Manrope-ExtraBold",
                     "IBMPlexMono-Regular", "IBMPlexMono-Medium", "IBMPlexMono-SemiBold"] {
            #expect(UIFont(name: name, size: 12) != nil, "\(name) is not registered")
        }
    }

    @Test func packColours() {
        #expect(Color(hexString: "#E0457B") != nil)
        #expect(Color(hexString: "E0457B") == nil)
        #expect(Color(hexString: "#E0457") == nil)
        #expect(Color(hexString: nil) == nil)
    }
}
