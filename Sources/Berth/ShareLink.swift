import BerthCore
import CryptoKit
import Foundation
import Network
import OSLog

/// Klavye-fare paylaşımı için Windows'tan gelen tek bağlantı: el sıkışma ve şifreli çerçeveler.
///
/// El sıkışma: Windows `SHARE1 <açık anahtar>` satırını yollar (X25519, base64), Mac kendi açık
/// anahtarıyla yanıtlar. Ortak sır HKDF-SHA256 ile (tuz: eşleştirme kodu, bilgi: "berth-share-1" +
/// iki açık anahtar) iki yönlü AES-256-GCM anahtarına açılır. Sonrası çerçeve: 4 bayt büyük sonlu
/// uzunluk + şifreli metin + 16 bayt etiket; nonce 4 sıfır bayt + 8 bayt büyük sonlu sayaç, her yönde
/// sıfırdan. Windows'un ilk şifreli iletisi `hello`; çözülemiyorsa kod yanlıştır ve bağlantı kapanır.
/// Kod ağdan hiç geçmez; dinleyen biri trafiği çözemez.
final class ShareLink: @unchecked Sendable {
    private static let log = Logger(subsystem: "io.github.brkhsdmr.berth", category: "InputShare")
    static let info = Data("berth-share-1".utf8)
    private static let maxFrame = 4 * 1024 * 1024

    let connection: NWConnection
    private let queue: DispatchQueue
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0
    private(set) var name = ""
    private(set) var authenticated = false
    private let blocked: Set<String>

    /// Kuyrukta çağrılır.
    var onReady: ((ShareLink) -> Void)?
    var onMessage: ((ShareLink, ShareMessage) -> Void)?
    var onClose: ((ShareLink) -> Void)?
    private var closed = false
    /// Bağlantı açık kaldıkça kendini tutar (ancak kapanınca bırakılır); yoksa el sıkışma bitmeden
    /// kimse tutmadığı için düşerdi.
    private var keepAlive: ShareLink?

    /// `line`: Windows'un ilk satırı. Biçim bozuksa nil.
    init?(connection: NWConnection, line: String, token: String, blocked: Set<String>, queue: DispatchQueue) {
        let parts = line.split(separator: " ")
        guard parts.count == 2, parts[0] == "SHARE1", let clientData = Data(base64Encoded: String(parts[1])),
              let clientKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: clientData), !token.isEmpty
        else { return nil }
        let own = Curve25519.KeyAgreement.PrivateKey()
        guard let secret = try? own.sharedSecretFromKeyAgreement(with: clientKey) else { return nil }
        let serverData = own.publicKey.rawRepresentation
        let keys = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(token.utf8),
                                                  sharedInfo: Self.info + clientData + serverData, outputByteCount: 64)
        let bytes = keys.withUnsafeBytes { Data($0) }
        sendKey = SymmetricKey(data: bytes.prefix(32))      // Mac → Windows
        receiveKey = SymmetricKey(data: bytes.suffix(32))   // Windows → Mac
        self.connection = connection
        self.queue = queue
        self.blocked = blocked
        connection.send(content: Data("SHARE1 \(serverData.base64EncodedString())\n".utf8), completion: .contentProcessed { _ in })
    }

    func start(buffer: Data) {
        keepAlive = self
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.finish()
            default: break
            }
        }
        // Kimliğini 10 sn içinde kanıtlamayan bağlantı kapanır.
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, !self.authenticated { self.close() }
        }
        process(buffer)
    }

    func send(_ message: ShareMessage) {
        queue.async { [self] in
            flushMove(force: true) // Tık ve tuş, önceki hareketin önüne geçmesin.
            write(message)
        }
    }

    /// Fare hareketi: ağ yetişemiyorsa (gönderilmeyi bekleyen çerçeve çoksa) biriken hareketler tek
    /// harekette toplanır; tıkanma sonrası imleç yüzlerce küçük adımla sürüklenmez.
    func sendMove(dx: Int, dy: Int) {
        queue.async { [self] in
            pendingDX += dx
            pendingDY += dy
            flushMove(force: false)
        }
    }

    private var pendingDX = 0, pendingDY = 0
    private var inFlight = 0
    private static let maxInFlight = 3

    private func flushMove(force: Bool) {
        guard pendingDX != 0 || pendingDY != 0, force || inFlight < Self.maxInFlight else { return }
        while pendingDX != 0 || pendingDY != 0 {
            let dx = Int16(clamping: pendingDX), dy = Int16(clamping: pendingDY)
            pendingDX -= Int(dx)
            pendingDY -= Int(dy)
            write(.move(dx: dx, dy: dy))
        }
    }

    private func write(_ message: ShareMessage) {
        guard !closed, let frame = seal(message.encoded()) else { return }
        inFlight += 1
        connection.send(content: frame, completion: .contentProcessed { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.inFlight -= 1
                self.flushMove(force: false)
            }
        })
    }

    func close() {
        queue.async { [self] in
            connection.cancel()
            finish()
        }
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        onClose?(self)
        keepAlive = nil
    }

    private static func nonce(_ counter: UInt64) -> AES.GCM.Nonce {
        var bytes = [UInt8](repeating: 0, count: 12)
        for i in 0..<8 { bytes[4 + i] = UInt8((counter >> (56 - 8 * UInt64(i))) & 0xFF) }
        return try! AES.GCM.Nonce(data: bytes)
    }

    private func seal(_ plain: Data) -> Data? {
        guard let box = try? AES.GCM.seal(plain, using: sendKey, nonce: Self.nonce(sendCounter)) else { return nil }
        sendCounter += 1
        let body = box.ciphertext + box.tag
        var length = UInt32(body.count).bigEndian
        return Data(bytes: &length, count: 4) + body
    }

    private func open(_ body: Data) -> Data? {
        guard body.count >= 16,
              let box = try? AES.GCM.SealedBox(nonce: Self.nonce(receiveCounter), ciphertext: body.dropLast(16), tag: body.suffix(16)),
              let plain = try? AES.GCM.open(box, using: receiveKey)
        else { return nil }
        receiveCounter += 1
        return plain
    }

    private func receive(_ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            if complete || error != nil {
                self.close()
                return
            }
            self.process(buffer + (data ?? Data()))
        }
    }

    private func process(_ incoming: Data) {
        var buffer = incoming
        while buffer.count >= 4 {
            let b = [UInt8](buffer.prefix(4))
            let length = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            guard length <= Self.maxFrame else { close(); return }
            guard buffer.count >= 4 + length else { break }
            let body = buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length)
            buffer = buffer.subdata(in: buffer.startIndex + 4 + length ..< buffer.endIndex)
            guard let plain = open(body), let message = ShareMessage(decoding: plain) else {
                Self.log.info("çözülemeyen çerçeve: kod yanlış ya da bozuk veri")
                close()
                return
            }
            handle(message)
            if closed { return }
        }
        receive(buffer)
    }

    private func handle(_ message: ShareMessage) {
        if !authenticated {
            guard case .hello(let name) = message else { close(); return }
            self.name = name
            if blocked.contains(name.lowercased()) {
                send(.blocked)
                queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.close() }
                return
            }
            authenticated = true
            send(.accepted)
            onReady?(self)
            return
        }
        if case .ping = message { send(.ping); return }
        onMessage?(self, message)
    }
}
