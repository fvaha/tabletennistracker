import Foundation

/// Prsten radnih frameova (YCbCr) — "snimi unatrag" bez spremanja na disk.
///
/// Rally je gotov prije nego što igrač stigne pritisnuti gumb, pa se frameovi
/// drže u prstenu i analiziraju nakon pritiska.
///
/// Zašto YCbCr, a ne samo svjetlina: detekcija loptice radi na razlici boje
/// prema pozadini (toplina), jer je boja jači signal od svjetline — pogotovo
/// kad je loptica bijela na bijeloj podlozi. Bez kroma nema robusne detekcije.
public final class FrameRingBuffer {

    public let capacity: Int

    private var storage: [YCbCrImage?]
    private var writeIndex = 0

    public private(set) var count = 0

    public init(capacity: Int) {
        precondition(capacity > 0, "kapacitet prstena mora biti pozitivan")
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    public func append(_ frame: YCbCrImage) {
        storage[writeIndex] = frame
        writeIndex = (writeIndex + 1) % capacity
        count = min(count + 1, capacity)
    }

    /// Zadnjih `n` frameova, kronološki (najstariji prvi).
    public func latest(_ n: Int) -> [YCbCrImage] {
        let available = snapshot()
        guard n < available.count, n > 0 else { return n <= 0 ? [] : available }
        return Array(available.suffix(n))
    }

    /// Cijeli prsten, kronološki.
    public func snapshot() -> [YCbCrImage] {
        guard count > 0 else { return [] }
        if count < capacity {
            return storage.prefix(count).compactMap { $0 }
        }
        return (storage[writeIndex...] + storage[..<writeIndex]).compactMap { $0 }
    }

    public func removeAll() {
        storage = Array(repeating: nil, count: capacity)
        writeIndex = 0
        count = 0
    }

    /// Koliko frameova stane u zadano trajanje.
    public static func requiredCapacity(frameRate: Double, seconds: Double) -> Int {
        max(1, Int((frameRate * seconds).rounded(.up)))
    }

    /// Zauzeće prstena u bajtovima (luma + dvije kroma ravnine).
    public static func memoryFootprint(width: Int, height: Int, capacity: Int) -> Int {
        width * height * 3 * capacity
    }
}
