import Foundation
import XCTest
@testable import hkotuner

final class DiscordAccountTests: XCTestCase {
    func testOnlyOfficialDiscordAuthorizationCanOpen() throws {
        let valid = try XCTUnwrap(URL(string: "https://discord.com/oauth2/authorize?scope=identify"))
        XCTAssertTrue(OnlineAccount.isDiscordAuthorization(valid))
        for value in [
            "http://discord.com/oauth2/authorize",
            "https://discord.com.example.org/oauth2/authorize",
            "https://discord.com@other.example/oauth2/authorize",
            "https://discord.com:444/oauth2/authorize",
            "https://discord.com/oauth2/authorize#fragment"
        ] {
            XCTAssertFalse(OnlineAccount.isDiscordAuthorization(try XCTUnwrap(URL(string: value))))
        }
    }

    func testCommunityResponseDecodesTheLinkedProfileAndAvatarRevision() throws {
        let payload = Data("""
        {
            "identity": {"id":"profile", "name":"Hkotuner name", "discord_avatar":"revision"},
            "can_link_discord": true,
            "discord_profile": {"username":"listener", "display_name":"Discord name"}
        }
        """.utf8)
        let community = try JSONDecoder().decode(OnlineAccount.Community.self, from: payload)
        XCTAssertEqual(community.identity.discordAvatar, "revision")
        XCTAssertEqual(community.discordProfile?.caption, "Discord name · @listener")
        XCTAssertEqual(community.canLinkDiscord, true)
    }
}
