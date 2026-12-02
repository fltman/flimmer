import Foundation
import Testing
@testable import SparkKit

// MOV is taken wherever MP4 is, a film is known as one by ONE list of extensions, and an
// animated GIF or PNG as a shot's picture is said to be what it is.
@Suite struct FilmTypesTests {
    static func file(_ name: String) -> URL { URL(fileURLWithPath: "/Users/someone/Movies/\(name)") }

    @Test(.swedish) func movIsUploadedAsQuickTimeWhereverMP4Is() {
        #expect(APIClient.uploadMimeType(for: Self.file("IMG_0042.MOV")) == "video/quicktime")
        #expect(APIClient.uploadMimeType(for: Self.file("Skärminspelning 2026-11-16.mov")) == "video/quicktime")
        #expect(APIClient.uploadMimeType(for: Self.file("film.mp4")) == "video/mp4")
        #expect(APIClient.uploadMimeType(for: Self.file("film.webm")) == "video/webm")
        // The canvas drop, the agent's upload and a take from a file all ask the same question.
        for name in ["a.mov", "A.MOV", "a.mp4", "a.webm", "a.png", "a.gif"] {
            #expect(APIClient.canvasDropRoute(for: Self.file(name)) == .media, "\(name)")
        }
        // MKV and AVI are not added.
        for name in ["a.mkv", "a.avi", "a.wmv", "a.m4v", "a.mov.txt", "mov"] {
            #expect(APIClient.canvasDropRoute(for: Self.file(name)) == .unsupported, "\(name)")
            #expect(APIClient.uploadMimeType(for: Self.file(name)) == nil, "\(name)")
        }
        #expect(APIClient.canvasDropTypes.contains("MP4, MOV, WebM"))
        #expect(UploadError.unsupportedType("a.mkv").errorDescription == "a.mkv kan inte laddas upp (tillåtet: PNG, JPEG, WebP, GIF, MP4, MOV, WebM).")
    }

    @Test func aFilmIsKnownByOneListOfExtensions() {
        #expect(APIClient.filmExtensions == ["mp4", "mov", "webm"])
        for path in ["/uploads/user/4f0c.mov", "/uploads/user/4F0C.MOV", "https://flimmer.example/uploads/user/a.mov?v=2", "/uploads/generated/render.mp4", "a.webm"] {
            #expect(APIClient.isFilmFile(path), "\(path)")
        }
        for path in ["/uploads/user/a.png", "/uploads/user/a.gif", "/uploads/user/mov", "/uploads/user/a.mov.png", ""] {
            #expect(!APIClient.isFilmFile(path), "\(path)")
        }
        // A take made from a canvas film says what the film is: a MOV is not sent as video/mp4.
        #expect(APIClient.filmMimeType(for: "/uploads/user/a.mov") == "video/quicktime")
        #expect(APIClient.filmMimeType(for: "/uploads/user/a.mp4") == "video/mp4")
        #expect(APIClient.filmMimeType(for: "/uploads/user/a.webm") == "video/webm")
        #expect(APIClient.filmMimeType(for: "/uploads/user/a.png") == nil)
    }

    static func take(_ asset: String) throws -> Take {
        let json = #"{"id":"t1","shotId":"s1","assetId":"a1","version":1,"isSelected":true,"asset":\#(asset)}"#
        return try JSONDecoder().decode(Take.self, from: Data(json.utf8))
    }

    @Test func aMovTakeIsAVideoByItsTypeItsMimeTypeOrItsName() throws {
        #expect(try Self.take(#"{"id":"a1","type":"video","url":"/uploads/user/x.mov","mimeType":"video/quicktime"}"#).isVideo)
        #expect(try Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.bin","mimeType":"video/quicktime"}"#).isVideo)
        #expect(try Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.MOV"}"#).isVideo)
        let mov = try Self.take(#"{"id":"a1","type":"video","url":"/uploads/user/x.mov","mimeType":"video/quicktime"}"#)
        #expect(mov.stillPath == nil, "a film without a thumbnail has no still: the film itself is never shown as a picture")
        #expect(!mov.isAnimatedStill)
    }

    @Test(.swedish) func anAnimatedPictureAsATakeIsSaidToBeOne() throws {
        // The server marks it at upload.
        #expect(try Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.png","mimeType":"image/png","metadata":{"source":"upload","animated":true}}"#).isAnimatedStill)
        #expect(try Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.gif","mimeType":"image/gif","metadata":{"animated":true}}"#).isAnimatedStill)
        // A GIF from before the mark: by its type or its name.
        #expect(try Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.gif","mimeType":"image/gif"}"#).isAnimatedStill)
        #expect(try Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.GIF"}"#).isAnimatedStill)
        // An ordinary still, a film, and a take without an asset are not.
        #expect(try !Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.png","mimeType":"image/png","metadata":{"source":"upload"}}"#).isAnimatedStill)
        #expect(try !Self.take(#"{"id":"a1","type":"image","url":"/uploads/user/x.png","metadata":{"animated":false}}"#).isAnimatedStill)
        #expect(try !Self.take(#"{"id":"a1","type":"video","url":"/uploads/user/x.mov","metadata":{"animated":true}}"#).isAnimatedStill)
        #expect(try !Self.take("null").isAnimatedStill)
        #expect(AnimatedStillText.help == "Bilden är animerad. Filmen visar dess första bildruta.")
        #expect(AnimatedStillText.spoken.contains("första bildrutan"))
    }

    @Test(.swedish) func aFilmThatCannotBeReadIsSaidInSwedishWithWhatToDo() {
        func message(_ body: String) -> String { APIClient.errorMessage(Data(body.utf8), status: 415) }
        #expect(message(#"{"error":"x","code":"film_not_readable","reason":"unreadable"}"#)
                == "Filen kunde inte läsas som film: den är tom, avbruten eller ingen filmfil. Exportera eller kopiera den igen från källan och lägg till den igen.")
        #expect(message(#"{"error":"x","code":"film_not_readable","reason":"no_picture"}"#).hasPrefix("Filen har ljud men ingen bild"))
        #expect(message(#"{"error":"x","code":"film_not_readable","reason":"wrong_container"}"#).hasPrefix("Filen är ingen QuickTime-film (MOV)"))
        #expect(message(#"{"error":"x","code":"film_not_readable"}"#).hasPrefix("Filen kunde inte läsas som film"), "a reason this app does not know")
        // Not the same answer as a format that is not accepted.
        #expect(message(#"{"error":"x","code":"media_format_refused","format":"nut"}"#).contains("formatet ”nut”"))
    }
}
