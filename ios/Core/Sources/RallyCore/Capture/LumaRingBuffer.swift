import Foundation

/// Jedan frame u luma (grayscale) obliku, smanjen na radnu rezoluciju.
///
/// Zašto luma: detekcija loptice radi na svjetlini (loptica je bijela ili
/// narančasta na tamnijoj podlozi), a luma zauzima 4x manje memorije od BGRA.
/// 240 fps × 3 s × 512² luma = ~190 MB, što je upotrebljivo; isti prozor u
/// BGRA bio bi ~750 MB i ne bi stao u razuman budžet.
public struct LumaFrame: Equatable, Sendable {

    /// Redni broj framea u sesiji snimanja.
    public let index: Int

    /// Vrijeme framea u sekundama od početka sesije.
    public let timestamp: Double

    public let width: Int
    public let height: Int

    /// Svjetlina, red-po-red, `width * height` bajtova.
    public let pixels: [UInt8]

    public init(index: Int, timestamp: Double, width: Int, height: Int, pixels: [UInt8]) {
        self.index = index
        self.timestamp = timestamp
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public var byteCount: Int { pixels.count }

    /// Vrijednost na (x, y); `nil` izvan granica.
    public func luma(x: Int, y: Int) -> UInt8? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        return pixels[y * width + x]
    }
}

public enum RingBufferError: Error, Equatable {
    case pixelCountMismatch(expected: Int, got: Int)
}

/// Prsten koji drži zadnjih N frameova — "snimi unatrag" bez spremanja na disk.
///
/// Ključna upotreba: rally je gotov prije nego što igrač stigne pritisnuti
/// gumb. Zato se frameovi stalno drže u prstenu, a na pritisak se analizira
/// posljednjih nekoliko sekundi.
public final class LumaRingBuffer {

    public let capacity: Int

    private var storage: [LumaFrame?]
    private var writeIndex = 0

    public private(set) var count = 0

    public init(capacity: Int) {
        precondition(capacity > 0, "kapacitet prstena mora biti pozitivan")
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    public func append(_ frame: LumaFrame) throws {
        let expected = frame.width * frame.height
        guard frame.pixels.count == expected else {
            throw RingBufferError.pixelCountMismatch(expected: expected, got: frame.pixels.count)
        }
        storage[writeIndex] = frame
        writeIndex = (writeIndex + 1) % capacity
        count = min(count + 1, capacity)
    }

    /// Zadnjih `n` frameova, kronološki (najstariji prvi).
    public func latest(_ n: Int) -> [LumaFrame] {
        let available = snapshot()
        guard n < available.count else { return available }
        guard n > 0 else { return [] }
        return Array(available.suffix(n))
    }

    /// Cijeli prsten, kronološki.
    public func snapshot() -> [LumaFrame] {
        guard count > 0 else { return [] }
        if count < capacity {
            return storage.prefix(count).compactMap { $0 }
        }
        let tail = storage[writeIndex...]
        let head = storage[..<writeIndex]
        return (tail + head).compactMap { $0 }
    }

    public func removeAll() {
        storage = Array(repeating: nil, count: capacity)
        writeIndex = 0
        count = 0
    }

    /// Koliko memorije zauzme prsten za zadani fps i trajanje — koristi se
    /// pri odluci o veličini prozora na uređaju.
    public static func requiredCapacity(frameRate: Double, seconds: Double) -> Int {
        Int((frameRate * seconds).rounded(.up))
    }

    public static func memoryFootprint(width: Int, height: Int, capacity: Int) -> Int {
        width * height * capacity
    }
}
