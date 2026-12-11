import Foundation

struct FlickGesture {
    struct Vector {
        let x: Double
        let y: Double
        let z: Double

        var magnitude: Double { (x * x + y * y + z * z).squareRoot() }

        func distance(to other: Self) -> Double {
            Self(x: x - other.x, y: y - other.y, z: z - other.z).magnitude
        }
    }

    private struct Motion {
        let time: Double
        let gravity: Vector
    }

    private struct Swing {
        let start: Motion
        var peakRate: Double
    }

    private var lastSampleTime: Double?
    private var steadySince: Double?
    private var anchor: Motion?
    private var swing: Swing?

    /// Match a short, deliberate wrist turn relative to how the phone is held.
    mutating func update(
        time: Double, gravity: Vector, rotation: Vector, acceleration: Vector
    ) -> Bool {
        if let previous = lastSampleTime, time - previous > 0.2 || time < previous {
            self = FlickGesture()
        }
        lastSampleTime = time
        let rate = rotation.magnitude

        if var swing {
            if time - swing.start.time > 0.34 {
                self.swing = nil
                anchor = nil
            } else {
                swing.peakRate = max(swing.peakRate, rate)
                self.swing = swing
                let turn = gravity.distance(to: swing.start.gravity)
                // A gravity-vector chord of 0.43 corresponds to about 25 degrees.
                if swing.peakRate >= 2.15 && turn >= 0.43 {
                    self = FlickGesture()
                    return true
                }
                return false
            }
        }

        // A motion starting on a flat surface is usually the phone being picked up.
        if rate < 0.95 && acceleration.magnitude < 0.22 && abs(gravity.z) < 0.94 {
            let since = steadySince ?? time
            steadySince = since
            if time - since >= 0.08 {
                anchor = Motion(time: time, gravity: gravity)
            }
        } else {
            steadySince = nil
            if let anchor, time - anchor.time <= 0.24, rate >= 1.40 {
                swing = Swing(start: anchor, peakRate: rate)
            }
        }
        return false
    }
}
