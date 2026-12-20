import Foundation
import Testing
@testable import Ziren

/// Exercises made of a pattern, media and instructions (contract/README.md "Exercise parts").
@Suite struct ExercisePartsTests {
    func fixtureExercises() throws -> [Exercise] {
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: contractURL("fixtures/sync/05_exercise_parts.json"))) as? [String: Any])
        let steps = try #require(obj["steps"] as? [[String: Any]])
        let data = try JSONSerialization.data(withJSONObject: try #require(steps[0]["push"]))
        return try Wire.decoder().decode(Changes.self, from: data).exercises
    }

    @Test func exercisePartsDecode() throws {
        let es = try fixtureExercises()
        #expect(es.count == 3)
        let video = es[0], text = es[1], both = es[2]
        #expect(video.pattern == nil)
        #expect(video.media?.kind == "video")
        #expect(video.media?.durationMS == 42000)
        #expect(video.media?.name == "Jaw release.mov")
        #expect(!video.isTextOnly)
        #expect(text.isTextOnly)
        #expect(text.instructions?.readAloud == true)
        #expect(both.pattern != nil && both.media?.kind == "audio")
    }

    @Test func exercisePartsRoundTrip() throws {
        for e in try fixtureExercises() {
            let data = try Wire.encoder().encode(e)
            #expect(try Wire.decoder().decode(Exercise.self, from: data) == e)
            if e.pattern == nil {
                let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                #expect(obj["pattern"] == nil || obj["pattern"] is NSNull)
            }
        }
    }

    @Test func readAloudDefaultsOff() throws {
        let i = try Wire.decoder().decode(Instructions.self, from: Data(#"{"text":"Breathe."}"#.utf8))
        #expect(i.readAloud == false)
    }

    @Test func estimateWithoutPattern() throws {
        var e = try fixtureExercises()[1]
        e.cue = Cue(text: "Jaw.")
        e.instructions = Instructions(text: "Small circles, slow jaw.", readAloud: true)
        var s = Step(exerciseID: e.id, repeatCount: 1, restSeconds: 5)
        s.tempoBPM = 90
        // The 5 s rest isn't played, so it isn't counted.
        #expect(abs((Estimate.stepSeconds(s, e) ?? -1) - 2.95) < 1e-9)

        var v = try fixtureExercises()[0]
        v.cue = Cue(text: "Watch.")
        #expect(abs((Estimate.stepSeconds(Step(exerciseID: v.id, repeatCount: 2), v) ?? -1) - 84.95) < 1e-9)
    }

    private func exercise(pattern: Pattern? = nil, media: Media? = nil, text: String? = nil) -> Exercise {
        Exercise(id: "e", updatedAt: Date(), name: "E", category: "other", tags: [], instrumentID: "piano", origin: "user",
                 pattern: pattern, media: media, instructions: text.map { Instructions(text: $0) }, cue: Cue(text: ""))
    }

    private func media(_ kind: String, ms: Int) -> Media {
        Media(sha256: String(repeating: "ab", count: 32), kind: kind, contentType: kind == "video" ? "video/mp4" : "audio/mp4",
              sizeBytes: 10, durationMS: ms, name: nil)
    }

    @Test func metaShowsParts() {
        #expect(ExerciseRow.meta(exercise(media: media("video", ms: 80_000))) == "Video · 1:20")
        #expect(ExerciseRow.meta(exercise(text: "Roll your shoulders.")) == "Text")
        let p = Pattern.blank(low: 48)
        let plain = ExerciseRow.meta(exercise(pattern: p))
        let both = ExerciseRow.meta(exercise(pattern: p, media: media("audio", ms: 5000)))
        #expect(both == plain + " · Audio · 0:05")
    }

    @Test func stepDetailNamesWhatHasNoRange() {
        #expect(exercise(media: media("video", ms: 1000)).stepDetail(range: nil, seconds: 7) == "Video · 7 sec")
        #expect(exercise(media: media("audio", ms: 1000)).stepDetail(range: nil, seconds: 7) == "Audio · 7 sec")
        #expect(exercise(text: "Breathe.").stepDetail(range: nil, seconds: 7) == "Text · 7 sec")
        #expect(exercise(pattern: Pattern.blank(low: 48)).stepDetail(range: "C3–G3", seconds: 7) == "C3–G3 · 7 sec")
    }

    @Test func lastPartCantBeRemoved() {
        let text = exercise(text: "Breathe.")
        #expect(!text.canRemove(.text))
        let both = exercise(pattern: Pattern.blank(low: 48), text: "Breathe.")
        #expect(both.canRemove(.text))
        #expect(both.canRemove(.pattern))
        #expect(!exercise(media: media("audio", ms: 1000)).canRemove(.media))
    }
}
