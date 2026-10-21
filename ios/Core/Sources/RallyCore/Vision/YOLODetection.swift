import CoreGraphics
import Foundation

/// Jedna detekcija iz YOLO modela.
///
/// Koordinate su **normalizirane (0–1) s ishodištem gore-lijevo**, isto kao
/// putanja loptice — pa se sve crta istim slojem preko previewa.
public struct YOLODetection: Equatable, Sendable {

    /// Normalizirani pravokutnik: x, y (gore-lijevo), širina, visina.
    public var rect: CGRect
    public var confidence: Double
    public var classIndex: Int
    public var label: String

    /// Identitet kroz frameove — dodjeljuje ga `BoxTracker`.
    public var trackID: Int?

    public init(
        rect: CGRect, confidence: Double, classIndex: Int, label: String, trackID: Int? = nil
    ) {
        self.rect = rect
        self.confidence = confidence
        self.classIndex = classIndex
        self.label = label
        self.trackID = trackID
    }
}

/// Imena COCO klasa koje model vraća (indeks = izlaz modela).
public enum YOLOClasses {

    public static let names: [String] = [
        "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck",
        "boat", "traffic light", "fire hydrant", "stop sign", "parking meter", "bench",
        "bird", "cat", "dog", "horse", "sheep", "cow", "elephant", "bear", "zebra",
        "giraffe", "backpack", "umbrella", "handbag", "tie", "suitcase", "frisbee",
        "skis", "snowboard", "sports ball", "kite", "baseball bat", "baseball glove",
        "skateboard", "surfboard", "tennis racket", "bottle", "wine glass", "cup", "fork",
        "knife", "spoon", "bowl", "banana", "apple", "sandwich", "orange", "broccoli",
        "carrot", "hot dog", "pizza", "donut", "cake", "chair", "couch", "potted plant",
        "bed", "dining table", "toilet", "tv", "laptop", "mouse", "remote", "keyboard",
        "cell phone", "microwave", "oven", "toaster", "sink", "refrigerator", "book",
        "clock", "vase", "scissors", "teddy bear", "hair drier", "toothbrush",
    ]

    public static let person = 0
    /// COCO "sports ball" — ponekad uhvati i lopticu.
    public static let sportsBall = 32
    /// COCO "dining table" — korisno kao gruba potvrda stola.
    public static let diningTable = 60

    public static func name(for index: Int) -> String {
        guard index >= 0, index < names.count else { return "klasa \(index)" }
        return names[index]
    }
}

/// Pretvorba izlaza YOLO modela u detekcije.
///
/// Model je NMS-free "end-to-end": izlaz je fiksno polje `[1, 300, 6]` gdje je
/// svaki red `[x1, y1, x2, y2, pouzdanost, klasa]` u **pikselima ulazne slike**
/// (npr. 640×640). Nema dijeljenja na ćelije, nema sidara — samo se prođe kroz
/// redove i zadrži ono što prelazi prag.
public enum YOLODecoder {

    /// Pretvori redove izlaza u detekcije.
    ///
    /// - Parameters:
    ///   - rows: polje redova `[x1, y1, x2, y2, confidence, classIndex]`.
    ///   - inputSize: stranica kvadratne ulazne slike (npr. 640) u čijim su
    ///     pikselima koordinate.
    ///   - classes: koje klase zadržati; `nil` = sve.
    ///   - minConfidence: najmanja pouzdanost da detekcija uđe u rezultat.
    public static func decode(
        rows: [[Double]],
        inputSize: Double,
        classes: Set<Int>? = nil,
        minConfidence: Double = 0.35
    ) -> [YOLODetection] {
        guard inputSize > 0 else { return [] }
        var result = [YOLODetection]()
        result.reserveCapacity(rows.count)

        for row in rows where row.count >= 6 {
            let confidence = row[4]
            guard confidence >= minConfidence else { continue }

            let classIndex = Int(row[5].rounded())
            if let classes, !classes.contains(classIndex) { continue }

            let x1 = min(row[0], row[2])
            let x2 = max(row[0], row[2])
            let y1 = min(row[1], row[3])
            let y2 = max(row[1], row[3])

            // Pikseli ulaza → normalizirano (0–1), s ishodištem gore-lijevo.
            let rect = CGRect(
                x: x1 / inputSize,
                y: y1 / inputSize,
                width: (x2 - x1) / inputSize,
                height: (y2 - y1) / inputSize
            )
            guard rect.width > 0, rect.height > 0 else { continue }

            result.append(YOLODetection(
                rect: rect,
                confidence: confidence,
                classIndex: classIndex,
                label: YOLOClasses.name(for: classIndex)
            ))
        }

        return result.sorted { $0.confidence > $1.confidence }
    }
}

/// Tracker okvira s identitetima — kao `HAILO_UNIQUE_ID` iz Hailo primjera.
///
/// Spaja detekcije iz susjednih frameova u trake po preklapanju (IoU) i
/// udaljenosti središta, pa svaka traka dobije cijeli broj koji se ne mijenja.
/// Bez toga se isti igrač svakog framea crta kao nova kutija.
public struct BoxTracker: Sendable {

    public struct Config: Sendable {
        /// Najmanje preklapanje (IoU) da se detekcija spoji s trakom.
        public var iouThreshold: Double
        /// Ako IoU ne uspije, spoji po pomaku središta manjem od ovoga (udio širine kadra).
        public var maxCenterDistance: Double
        /// Koliko frameova traka živi bez detekcije prije nego se obriše.
        public var maxMissed: Int
        /// Najmanja pouzdanost da detekcija uopće uđe u tracker.
        public var minConfidence: Double
        /// Najveći skok središta (udio kadra) — sprječava spajanje dva igrača.
        public var maxJump: Double
        /// Odbaci traku koja se **ne kreće**.
        ///
        /// Uključeno za lopticu: model lažno detektira statične objekte (zid,
        /// odsjaj, bijela mrlja na stolu), a oni se po preklapanju drže
        /// zauvijek — loptica se onda nikad ne prati. Igrač smije stajati, pa
        /// je tamo isključeno.
        public var requiresMotion: Bool
        /// Koliko uzastopnih detekcija gledamo pri provjeri kretanja.
        public var motionWindow: Int
        /// Najmanji ukupni put središta (udio širine kadra) u tom prozoru.
        /// Prozor je u **frameovima**, ne u sekundama, pa prag ne ovisi o fps-u.
        public var minMotionTravel: Double

        public init(
            iouThreshold: Double = 0.2,
            maxCenterDistance: Double = 0.12,
            maxMissed: Int = 10,
            minConfidence: Double = 0.35,
            maxJump: Double = 0.25,
            requiresMotion: Bool = false,
            motionWindow: Int = 15,
            minMotionTravel: Double = 0.01
        ) {
            self.iouThreshold = iouThreshold
            self.maxCenterDistance = maxCenterDistance
            self.maxMissed = maxMissed
            self.minConfidence = minConfidence
            self.maxJump = maxJump
            self.requiresMotion = requiresMotion
            self.motionWindow = motionWindow
            self.minMotionTravel = minMotionTravel
        }
    }

    private struct Track {
        var rect: CGRect
        var confidence: Double
        var classIndex: Int
        var id: Int
        var missed: Int
    }

    /// Kandidat koji još **nije** postao traka.
    ///
    /// Koristi se samo kad `requiresMotion` traži dokaz kretanja: detekcija se
    /// prvo skupi ovdje, a traka nastane tek kad se kandidat u međuvremenu
    /// pomaknuo. Statični objekt (zid, odsjaj, bijela mrlja na stolu) tako
    /// **nikad** ne postane traka — pa nikad ni ne treperi na ekranu. Da se
    /// traka stvarala odmah pa odbacivala, lažni pogodak bi se iznova uzimao
    /// svakih `motionWindow` frameova.
    private struct Pending {
        var rect: CGRect
        var confidence: Double
        var classIndex: Int
        /// Gdje je kandidat prvi put viđen — od toga se mjeri pomak.
        var origin: CGPoint
        /// Koliko frameova kandidat postoji (dokazni rok).
        var age: Int
        /// Koliko frameova zaredom bez detekcije.
        var missed: Int
    }

    /// Središte pravokutnika u normaliziranim koordinatama.
    private static func center(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        Double(hypot(a.x - b.x, a.y - b.y))
    }

    private var tracks: [Track] = []
    private var pending: [Pending] = []
    private var nextID = 1
    public var config: Config

    public init(config: Config = Config()) {
        self.config = config
    }

    public mutating func reset() {
        tracks.removeAll()
        pending.removeAll()
        nextID = 1
    }

    /// Dodijeli identitete detekcijama i vrati ih (s postavljenim `trackID`).
    public mutating func update(_ detections: [YOLODetection]) -> [YOLODetection] {
        var result = [YOLODetection]()
        var usedTracks = Set<Int>()

        // Detekcije su sortirane po pouzdanosti (najsigurnije prve) — one prve
        // uzimaju najbolju traku, pa identitet ne skače.
        let candidates = detections.filter { $0.confidence >= config.minConfidence }

        // Kandidati koji još nisu trake stare jedan frame. Oni koji se ovaj
        // frame potvrde kretanjem postaju trake u petlji niže; ostali dobiju
        // `motionWindow` frameova dokaznog roka.
        for index in pending.indices {
            pending[index].age += 1
            pending[index].missed += 1
        }
        pending.removeAll { $0.age > config.motionWindow || $0.missed > config.maxMissed }

        for var detection in candidates {
            var bestIndex: Int?
            var bestScore = -Double.infinity

            for (index, track) in tracks.enumerated() {
                if usedTracks.contains(track.id) { continue }
                guard track.classIndex == detection.classIndex else { continue }

                let overlap = iou(track.rect, detection.rect)
                let center = centerDistance(track.rect, detection.rect)
                guard center <= config.maxJump else { continue }

                let matches = overlap >= config.iouThreshold || center <= config.maxCenterDistance
                guard matches else { continue }

                // Prednost: veće preklapanje, pa manji pomak.
                let score = overlap * 2 - center
                if score > bestScore {
                    bestScore = score
                    bestIndex = index
                }
            }

            if let index = bestIndex {
                let id = tracks[index].id
                usedTracks.insert(id)
                tracks[index].rect = detection.rect
                tracks[index].confidence = detection.confidence
                tracks[index].missed = 0
                detection.trackID = id
                result.append(detection)
                continue
            }

            // Nema trake za ovu detekciju.
            if config.requiresMotion {
                // Traka nastaje samo uz dokaz kretanja.
                if let id = promote(detection) {
                    usedTracks.insert(id)
                    detection.trackID = id
                    result.append(detection)
                }
                continue
            }

            let id = nextID
            nextID += 1
            tracks.append(Track(
                rect: detection.rect, confidence: detection.confidence,
                classIndex: detection.classIndex, id: id, missed: 0
            ))
            usedTracks.insert(id)
            detection.trackID = id
            result.append(detection)
        }

        // Trake bez detekcije ovaj frame: ostari, pa umri.
        for index in tracks.indices where !usedTracks.contains(tracks[index].id) {
            tracks[index].missed += 1
        }
        tracks.removeAll { $0.missed > config.maxMissed }

        return result
    }

    /// Pokušaj od detekcije načiniti traku — **samo ako se kandidat pomaknuo**.
    ///
    /// Vraća novi identitet ako je traka stvorena, inače `nil` (kandidat je
    /// zapamćen i čeka dokaz kretanja).
    ///
    /// Ovo je ono što drži lopticu: model lažno detektira statične objekte, a
    /// oni se po preklapanju drže zauvijek — loptica se onda nikad ne prati.
    private mutating func promote(_ detection: YOLODetection) -> Int? {
        let center = Self.center(detection.rect)

        var best: Int?
        var bestDistance = Double.infinity
        for (index, candidate) in pending.enumerated() {
            guard candidate.classIndex == detection.classIndex else { continue }
            let distance = centerDistance(candidate.rect, detection.rect)
            guard distance <= config.maxJump, distance < bestDistance else { continue }
            bestDistance = distance
            best = index
        }

        guard let index = best else {
            // Prvi put viđen — zapamti i čekaj da se pomakne.
            pending.append(Pending(
                rect: detection.rect,
                confidence: detection.confidence,
                classIndex: detection.classIndex,
                origin: center,
                age: 0,
                missed: 0
            ))
            return nil
        }

        guard Self.distance(pending[index].origin, center) >= config.minMotionTravel else {
            // Još miruje: upamti novu poziciju, dokazni rok teče dalje.
            pending[index].rect = detection.rect
            pending[index].confidence = detection.confidence
            pending[index].missed = 0
            return nil
        }

        // Dokazano kretanje — od ovoga je traka.
        pending.remove(at: index)
        let id = nextID
        nextID += 1
        tracks.append(Track(
            rect: detection.rect,
            confidence: detection.confidence,
            classIndex: detection.classIndex,
            id: id,
            missed: 0
        ))
        return id
    }

    /// Broj živih traka (za prikaz).
    public var trackCount: Int { tracks.count }

    // MARK: - Geometrija

    private func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let intersection = a.intersection(b)
        guard !intersection.isNull else { return 0 }
        let area = Double(intersection.width * intersection.height)
        let union = Double(a.width * a.height + b.width * b.height) - area
        guard union > 0 else { return 0 }
        return area / union
    }

    private func centerDistance(_ a: CGRect, _ b: CGRect) -> Double {
        Double(hypot(a.midX - b.midX, a.midY - b.midY))
    }
}
