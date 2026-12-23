// Signature des mises à jour d'Explorateur (pour l'éditeur uniquement).
//
//   swift tools/sign-update.swift init                      crée la paire de clés (une seule fois)
//   swift tools/sign-update.swift sign <fichier.dmg> <X.Y>  écrit <fichier.dmg>.sig, à publier avec le .dmg
//
// La clé PRIVÉE est dans ~/.config/explorateur/mises-a-jour-privee.key (hors du dépôt). Sauvegardez-la :
// sans elle, les apps déjà installées refuseront les prochaines mises à jour. Ne la publiez jamais.
import Foundation
import CryptoKit

let keyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/explorateur/mises-a-jour-privee.key")
func fail(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "init":
    if FileManager.default.fileExists(atPath: keyURL.path) { fail("Une clé existe déjà : je ne l'écrase pas.") }
    let key = Curve25519.Signing.PrivateKey()
    try! FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard FileManager.default.createFile(atPath: keyURL.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600]) else { fail("Impossible d'écrire la clé.") }
    print(key.publicKey.rawRepresentation.base64EncodedString())   // clé publique, pour Sources/Updater.swift
case "sign":
    guard args.count == 3, let dmg = try? Data(contentsOf: URL(fileURLWithPath: args[1])) else { fail("Utilisation : sign <fichier.dmg> <version>") }
    guard let s = try? String(contentsOf: keyURL, encoding: .utf8), let raw = Data(base64Encoded: s.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("Clé privée introuvable : \(keyURL.path)") }
    let sha = SHA256.hash(data: dmg).map { String(format: "%02x", $0) }.joined()
    let sig = try! key.signature(for: Data("explorateur-maj:\(args[2]):\(sha)".utf8))
    try! Data((sig.base64EncodedString() + "\n").utf8).write(to: URL(fileURLWithPath: args[1] + ".sig"))
    print("✓ \(args[1]).sig (version \(args[2]))")
default: fail("Commandes : init | sign <fichier.dmg> <version>")
}
