import Foundation
import Combine
import CryptoKit

@MainActor
public final class LicenseManager: ObservableObject {
    public static let shared = LicenseManager()

    private let userDefaultsKey = "com.arielkap.CoreDeck.isPro"
    private let licenseKeyStore = "com.arielkap.CoreDeck.licenseKey"

    // Official Master Ed25519 Public Key (32 bytes raw representation)
    private static let masterPublicKeyHex = "0f181a71a9a36b7937e5ec0249d104b5c2d9ac69827983094a33ff8150dd1dc4"

    @Published public var isPro: Bool = false
    @Published public var licenseKey: String = ""
    @Published public var inputKey: String = ""
    @Published public var isActivating: Bool = false
    @Published public var activationError: String? = nil
    @Published public var showActivationSheet: Bool = false

    private init() {
        let storedKey = UserDefaults.standard.string(forKey: licenseKeyStore) ?? ""
        if Self.verifyLicenseSignature(key: storedKey) {
            self.isPro = true
            self.licenseKey = storedKey
        } else {
            self.isPro = false
            self.licenseKey = ""
            UserDefaults.standard.set(false, forKey: userDefaultsKey)
        }
    }

    public func activate(key: String, lang: AppLanguage? = nil) async -> Bool {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLang = lang ?? (UserDefaults.standard.string(forKey: "com.arielkap.CoreDeck.language") == "pl" ? .pl : .en)

        guard !cleanKey.isEmpty else {
            self.activationError = resolvedLang == .pl ? "Wprowadź klucz licencyjny" : "Please enter a license key"
            return false
        }

        self.isActivating = true
        self.activationError = nil

        // Asymmetric Cryptographic Verification (Curve25519 / Ed25519)
        if Self.verifyLicenseSignature(key: cleanKey) {
            self.markProUnlocked(key: cleanKey)
            self.isActivating = false
            return true
        } else {
            self.activationError = resolvedLang == .pl ? "Nieprawidłowy klucz lub sfałszowany podpis" : "Invalid license key or signature"
            self.isActivating = false
            return false
        }
    }

    public static func verifyLicenseSignature(key: String) -> Bool {
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }

        let payload = String(parts[0])
        let sigString = String(parts[1])

        guard payload.hasPrefix("CORE-PRO-"), !sigString.isEmpty else { return false }
        guard let pubKeyData = hexToData(masterPublicKeyHex),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyData) else {
            return false
        }

        let sigData: Data?
        if sigString.count == 128 { // Hex format (64 bytes)
            sigData = hexToData(sigString)
        } else { // Base64 or Base64URL format
            var base64 = sigString.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let rem = base64.count % 4
            if rem != 0 {
                base64.append(String(repeating: "=", count: 4 - rem))
            }
            sigData = Data(base64Encoded: base64)
        }

        guard let signature = sigData, signature.count == 64 else { return false }
        guard let payloadData = payload.data(using: .utf8) else { return false }

        return publicKey.isValidSignature(signature, for: payloadData)
    }

    public static func hexToData(_ hex: String) -> Data? {
        let utf8 = Array(hex.utf8)
        guard !utf8.isEmpty, utf8.count.isMultiple(of: 2) else { return nil }

        var data = Data()
        data.reserveCapacity(utf8.count / 2)

        func nibble(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48           // '0'...'9'
            case 65...70: return byte - 55           // 'A'...'F'
            case 97...102: return byte - 87          // 'a'...'f'
            default: return nil
            }
        }

        var idx = 0
        while idx < utf8.count {
            guard let hi = nibble(utf8[idx]), let lo = nibble(utf8[idx + 1]) else {
                return nil
            }
            data.append((hi << 4) | lo)
            idx += 2
        }
        return data
    }

    private func markProUnlocked(key: String) {
        self.isPro = true
        self.licenseKey = key
        UserDefaults.standard.set(true, forKey: userDefaultsKey)
        UserDefaults.standard.set(key, forKey: licenseKeyStore)
        self.showActivationSheet = false
    }

    public func deactivate() {
        self.isPro = false
        self.licenseKey = ""
        UserDefaults.standard.set(false, forKey: userDefaultsKey)
        UserDefaults.standard.removeObject(forKey: licenseKeyStore)
    }
}
