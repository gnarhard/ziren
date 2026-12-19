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
        #expect(abs((Estimate.stepSeconds(s, e) ?? -1) - 7.95) < 1e-9)

        var v = try fixtureExercises()[0]
        v.cue = Cue(text: "Watch.")
        #expect(abs((Estimate.stepSeconds(Step(exerciseID: v.id, repeatCount: 2), v) ?? -1) - 84.95) < 1e-9)
    }
}
