import Testing
@testable import ArohaCore
@Test func redacts() { #expect(!Log.redact("x?api_key=abc&y=1").contains("abc")) }
