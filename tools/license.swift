// Outil de licences d'Explorateur (pour le vendeur uniquement).
//
//   swift tools/license.swift init                  crée la paire de clés (une seule fois)
//   swift tools/license.swift make "Nom" "courriel"  génère une clé de licence pour un client
//   swift tools/license.swift verify "EXPL-…"        vérifie une clé
//
// La clé PRIVÉE est stockée dans ~/.config/explorateur/licence-privee.key (hors du dépôt).
// Sauvegardez-la : sans elle, impossible de générer de nouvelles clés compatibles.
// Ne la publiez jamais : quiconque l'a peut fabriquer des licences.
import Foundation
import CryptoKit

let keyURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/explorateur/licence-privee.key")

func b64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}
func fromB64url(_ s: String) -> Data? {
    var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while t.count % 4 != 0 { t += "=" }
    return Data(base64Encoded: t)
}
func fail(_ msg: String) -> Never { FileHandle.standardError.write(Data((msg + "\n").utf8)); exit(1) }

func loadPrivateKey() -> Curve25519.Signing.PrivateKey {
    guard let s = try? String(contentsOf: keyURL, encoding: .utf8),
          let raw = Data(base64Encoded: s.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { fail("Clé privée introuvable : lancez d'abord « swift tools/license.swift init ».") }
    return key
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "init":
    if FileManager.default.fileExists(atPath: keyURL.path) {
        fail("Une clé privée existe déjà dans \(keyURL.path) : je ne l'écrase pas.")
    }
    let key = Curve25519.Signing.PrivateKey()
    try! FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! key.rawRepresentation.base64EncodedString().write(to: keyURL, atomically: true, encoding: .utf8)
    try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    print("Clé privée enregistrée : \(keyURL.path)")
    print("Clé publique (à mettre dans Sources/Licensing.swift) :")
    print(key.publicKey.rawRepresentation.base64EncodedString())

case "make":
    guard args.count >= 3 else { fail("Utilisation : swift tools/license.swift make \"Nom\" \"courriel\"") }
    let key = loadPrivateKey()
    let iso = ISO8601DateFormatter().string(from: Date())
    let payload = try! JSONSerialization.data(withJSONObject: ["n": args[1], "e": args[2], "i": iso], options: [.sortedKeys])
    let sig = try! key.signature(for: payload)
    print("EXPL-\(b64url(payload)).\(b64url(sig))")

case "verify":
    guard args.count >= 2 else { fail("Utilisation : swift tools/license.swift verify \"EXPL-…\"") }
    let key = loadPrivateKey()
    let s = args[1].components(separatedBy: .whitespacesAndNewlines).joined()
    guard s.hasPrefix("EXPL-") else { fail("Format invalide") }
    let parts = s.dropFirst(5).split(separator: ".")
    guard parts.count == 2, let p = fromB64url(String(parts[0])), let sig = fromB64url(String(parts[1])),
          key.publicKey.isValidSignature(sig, for: p) else { fail("Clé INVALIDE") }
    print("Clé valide : \(String(data: p, encoding: .utf8)!)")

default:
    fail("Commandes : init | make \"Nom\" \"courriel\" | verify \"EXPL-…\"")
}
