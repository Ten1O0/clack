import Foundation
import Testing
@testable import Tacto

@Test(arguments: [
    ("clack://on", URLCommand.on),
    ("clack://off", .off),
    ("clack://toggle", .toggle),
    ("clack://volume/30", .volume(0.3)),
    ("clack://volume/150", .volume(1)),
    ("clack://volume/-5", .volume(0)),
    ("clack://profile/topre", .profile("topre")),
])
func URLCommandParsesSupportedRoutes(address: String, expected: URLCommand) throws {
    #expect(URLCommand.parse(try #require(URL(string: address))) == expected)
}

@Test(arguments: [
    "clack://volume/abc", "clack://volume/nan", "clack://profile/nope", "clack://profile/topre/extra",
    "clack://toggle/extra", "clack://invalid@toggle", "clack://toggle:12", "https://toggle",
])
func URLCommandRejectsUnsupportedRoutes(address: String) throws {
    #expect(URLCommand.parse(try #require(URL(string: address))) == nil)
}
