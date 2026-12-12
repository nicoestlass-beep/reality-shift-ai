import Foundation

/// One Euro filter (Casiez et al., CHI 2012): low jitter when still, low lag when moving.
/// Used to stabilize face / hand landmarks frame to frame before drawing anything on them.
public struct OneEuroFilter: Sendable {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double
    private var xPrev: Double?
    private var dxPrev: Double = 0
    private var tPrev: Double?

    public init(minCutoff: Double = 1.0, beta: Double = 0.02, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff; self.beta = beta; self.dCutoff = dCutoff
    }

    private static func alpha(_ cutoff: Double, _ dt: Double) -> Double {
        let tau = 1.0 / (2 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    public mutating func filter(_ x: Double, timestamp t: Double) -> Double {
        guard let xp = xPrev, let tp = tPrev, t > tp else {
            xPrev = x; tPrev = t
            return x
        }
        let dt = t - tp
        let dx = (x - xp) / dt
        let aD = Self.alpha(dCutoff, dt)
        let dxHat = aD * dx + (1 - aD) * dxPrev
        let cutoff = minCutoff + beta * abs(dxHat)
        let a = Self.alpha(cutoff, dt)
        let xHat = a * x + (1 - a) * xp
        xPrev = xHat; dxPrev = dxHat; tPrev = t
        return xHat
    }

    public mutating func reset() { xPrev = nil; tPrev = nil; dxPrev = 0 }
}

/// Filters a fixed-size list of 2D points (landmarks). Resets when the count changes
/// (track lost / different person).
public struct PointSetFilter: Sendable {
    private var xs: [OneEuroFilter] = []
    private var ys: [OneEuroFilter] = []
    public var minCutoff: Double
    public var beta: Double

    public init(minCutoff: Double = 1.2, beta: Double = 0.03) { self.minCutoff = minCutoff; self.beta = beta }

    public mutating func filter(_ points: [(x: Double, y: Double)], timestamp: Double) -> [(x: Double, y: Double)] {
        if xs.count != points.count {
            xs = Array(repeating: OneEuroFilter(minCutoff: minCutoff, beta: beta), count: points.count)
            ys = xs
        }
        var out: [(x: Double, y: Double)] = []
        out.reserveCapacity(points.count)
        for (i, p) in points.enumerated() {
            out.append((xs[i].filter(p.x, timestamp: timestamp), ys[i].filter(p.y, timestamp: timestamp)))
        }
        return out
    }

    public mutating func reset() { xs = []; ys = [] }
}
