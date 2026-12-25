#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftData
import UIKit

enum DashboardTestData {
    static func insert(into context: ModelContext) throws {
        let calendar = Calendar.current
        let now = Date.now
        let lift = PlanMovement(name: "Barbell Bench Press", catalogueID: "bench-press")
        let movement = PlanMovement(name: "Barbell Overhead Press", catalogueID: "ohp")
        let plan = try TrainingPlan(title: "Push day", programme: "Push / Pull / Legs",
                                    weekday: calendar.component(.weekday, from: now), items: [lift, movement])
        context.insert(plan)
        context.insert(try TrainingPlan(title: "Pull day", programme: plan.programme, weekday: 0, items: [
            PlanMovement(name: "Bent-Over Barbell Row", catalogueID: "barbell-row")
        ]))
        context.insert(try TrainingPlan(title: "Leg day", programme: "Lower Body", weekday: 0, items: [
            PlanMovement(name: "Barbell Back Squat", catalogueID: "squat")
        ]))
        let samples = [(28, 72.5, 84.6), (22, 77.5, 84.8), (16, 77.5, 84.2),
                       (10, 80.0, 83.7), (6, 82.5, 83.9), (3, 80.0, 83.4), (1, 85.0, 83.1)]
        // Squat stays at one weight, so the review has a stalled lift whatever day the tests run on.
        func squat(_ end: Date) -> WorkoutExercise {
            WorkoutExercise(name: "Barbell Back Squat", sets: [LoggedSet(weight: "100", reps: "5", completedAt: end)],
                            catalogueID: "squat")
        }
        if let start = calendar.date(byAdding: .day, value: -35, to: now) {
            let workout = WorkoutSession()
            workout.startedAt = start
            workout.finishedAt = start.addingTimeInterval(1800)
            try workout.replaceExercises([squat(start.addingTimeInterval(1800))])
            context.insert(workout)
            try WorkoutSetIndex.update(workout, in: context)
        }
        for (offset, load, weight) in samples {
            guard let start = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let end = start.addingTimeInterval(1800)
            let set = LoggedSet(weight: String(load), reps: "5", completedAt: end)
            let workout = WorkoutSession()
            workout.startedAt = start
            workout.finishedAt = end
            try workout.replaceExercises([WorkoutExercise(name: lift.name, sets: [set], catalogueID: lift.catalogueID), squat(end)])
            context.insert(workout)
            try WorkoutSetIndex.update(workout, in: context)
            context.insert(WeighIn(kilograms: weight, recordedAt: start))
        }
        context.insert(OneRepMax(exerciseKey: "bench-press", exerciseName: "Bench Press", date: now, kilograms: 110))
        for (offset, colour) in [(28, UIColor.systemBlue), (1, UIColor.systemGreen)] {
            let size = CGSize(width: 900, height: 1200)
            let picture = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { canvas in
                colour.setFill()
                canvas.fill(CGRect(origin: .zero, size: size))
            }
            let photo = ProgressPhoto(pose: "Front", data: picture, kilograms: 84)
            photo.date = calendar.date(byAdding: .day, value: -offset, to: now) ?? now
            context.insert(photo)
        }
        try context.save()
    }

    /// Twelve weeks of made-up training for the screenshots: four days in order, with an assisted, an added-weight
    /// and a timed exercise, and weights wide enough to test the fields.
    static func insertSamples(into context: ModelContext) throws {
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now) ?? .now
        typealias Lift = (name: String, id: String?, sets: Int, low: Int, high: Int, start: Double, step: Double, metric: ExerciseMetric?)
        let days: [(String, [Lift])] = [
            ("Push", [("Bench Press", "bench-press", 4, 6, 8, 85, 1.25, nil), ("Overhead Press", "ohp", 3, 8, 10, 45, 0.5, nil),
                      ("Weighted Dip", nil, 3, 6, 10, 10, 1.25, .added), ("Lateral Raise", nil, 3, 12, 15, 8, 0.25, nil)]),
            ("Pull", [("Bent-Over Barbell Row", "barbell-row", 4, 6, 8, 75, 1.25, nil), ("Assisted Pull-Up", nil, 3, 6, 10, 32.5, -1.25, .assisted),
                      ("Hammer Curl", nil, 3, 10, 12, 14, 0.25, nil)]),
            ("Legs", [("Back Squat", "squat", 4, 6, 8, 102.5, 1.25, nil), ("Romanian Deadlift", nil, 3, 8, 10, 87.5, 1.25, nil),
                      ("Leg Press", nil, 3, 10, 12, 170, 2.5, nil), ("Calf Raise", nil, 3, 12, 15, 80, 1, nil)]),
            ("Upper", [("Incline Bench Press", nil, 4, 8, 10, 62.5, 1.25, nil), ("Chest-Supported Row", nil, 3, 8, 12, 55, 1.25, nil),
                       ("Plank", nil, 3, 45, 60, 0, 0, .timed)])
        ]
        let plans = try days.map { day, lifts in
            try TrainingPlan(title: day, programme: "Push Pull Legs Upper", weekday: 0, items: lifts.map {
                PlanMovement(name: $0.name, sets: $0.sets, lower: $0.low, upper: $0.high, catalogueID: $0.id, metric: $0.metric)
            })
        }
        plans.forEach { context.insert($0) }
        UserDefaults.standard.set(ProgrammeDayOrder.preference(plans), forKey: ProgrammeDayOrder.preferenceKey)
        UserDefaults.standard.set(185.0, forKey: BodyMassIndex.heightPreference)

        // Mondays, Tuesdays, Thursdays and Fridays in effect: the newest workout is Pull, yesterday, so Legs is next.
        let offsets = [1: 1, 0: 2, 3: 4, 2: 6]
        for week in 0..<12 {
            for (index, plan) in plans.enumerated() {
                guard let offset = offsets[index],
                      let start = calendar.date(byAdding: .day, value: -(week * 7 + offset), to: noon) else { continue }
                var end = start
                let entries = try plan.items().enumerated().map { place, item in
                    let lift = days[index].1[place]
                    let load = ((lift.start + lift.step * Double(11 - week)) / 1.25).rounded() * 1.25
                    var entry = item.exercise(planID: plan.id)
                    entry.sets = (0..<item.sets).map { set in
                        end = end.addingTimeInterval(210)
                        let reps = item.metric == .timed ? item.lower + 5 * (2 - set) : max(item.lower - 1, item.upper - set - week % 2)
                        return LoggedSet(weight: item.metric == .timed ? "" : load.kilogramText, reps: "\(reps)", completedAt: end, metric: item.metric)
                    }
                    return entry
                }
                let workout = WorkoutSession()
                workout.startedAt = start
                workout.finishedAt = end
                try workout.replaceExercises(entries)
                context.insert(workout)
                try WorkoutSetIndex.update(workout, in: context)
            }
        }
        for day in 0..<34 where day % 5 != 3 {
            let wobble = [0.3, -0.2, 0.1, -0.4, 0.2, 0, -0.1][day % 7]
            context.insert(WeighIn(kilograms: ((82.4 + Double(day) * 0.045 + wobble) * 10).rounded() / 10,
                                   recordedAt: calendar.date(byAdding: .day, value: -day, to: noon.addingTimeInterval(-18_000)) ?? noon))
        }
        for (name, key, best) in [("Deadlift", "deadlift", 185.0), ("Squat", "squat", 155), ("Bench Press", "bench-press", 115)] {
            for step in 0..<4 {
                context.insert(OneRepMax(exerciseKey: key, exerciseName: name,
                                         date: calendar.date(byAdding: .day, value: -(step * 45 + 9), to: noon) ?? noon,
                                         kilograms: best - Double(step) * 5))
            }
        }
        for (site, value) in [("Waist", 84.5), ("Chest", 104), ("Upper arm", 38.5)] {
            context.insert(BodyMeasurement(site: site, value: value))
        }
        for pose in ["Front", "Side", "Back"] {
            for (day, colour) in [(110, UIColor.systemGray3), (3, UIColor.systemGray)] {
                let size = CGSize(width: 900, height: 1200)
                let picture = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { canvas in
                    colour.setFill()
                    canvas.fill(CGRect(origin: .zero, size: size))
                }
                let photo = ProgressPhoto(pose: pose, data: picture, kilograms: day > 100 ? 86.2 : 82.7)
                photo.date = calendar.date(byAdding: .day, value: -day, to: noon) ?? noon
                context.insert(photo)
            }
        }
        try context.save()
    }
}
#endif
