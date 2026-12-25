import Testing
@testable import MusicvisCore

@Suite("Settings parser")
struct SettingsTests {
    @Test func mergesPartialSettingsWithDefaults() throws {
        let parsed = try SettingsParser.parseSettingsJSON(#"{"smoothing":0.4}"#)
        #expect(parsed.smoothing == 0.4)
        #expect(parsed.lineWidth == AppSettings.default.lineWidth)
    }

    @Test func dropsUnknownKeysAndValuesOfWrongType() throws {
        let parsed = try SettingsParser.parseSettingsJSON(
            #"{"smoothing":"high","lineWidth":5,"bogus":1,"showAlbum":true,"artworkBlur":true,"showNothingPlaying":1}"#
        )
        #expect(parsed.smoothing == AppSettings.default.smoothing)
        #expect(parsed.lineWidth == 5)
        #expect(parsed.showAlbum == true)
        #expect(parsed.artworkBlur == AppSettings.default.artworkBlur)
        #expect(parsed.showNothingPlaying == AppSettings.default.showNothingPlaying)
    }

    @Test func fallsBackToDefaultsForNonObjectJSON() throws {
        #expect(try SettingsParser.parseSettingsJSON("null") == AppSettings.default)
        #expect(try SettingsParser.parseSettingsJSON("[1,2]") == AppSettings.default)
    }

    @Test func throwsOnBrokenJSON() {
        #expect(throws: (any Error).self) {
            try SettingsParser.parseSettingsJSON("{")
        }
    }
}
