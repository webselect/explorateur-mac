// Dessine l'icône de l'app (dessin original : dossier jaune sur fond bleu) en PNG 1024×1024.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Fond arrondi
let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.45, blue: 0.86, alpha: 1),
           ending: NSColor(calibratedRed: 0.10, green: 0.28, blue: 0.62, alpha: 1))!.draw(in: bg, angle: -90)

// Dos du dossier avec onglet
let back = NSBezierPath()
back.move(to: NSPoint(x: 210, y: 270))
back.line(to: NSPoint(x: 210, y: 690))
back.curve(to: NSPoint(x: 245, y: 725), controlPoint1: NSPoint(x: 210, y: 710), controlPoint2: NSPoint(x: 225, y: 725))
back.line(to: NSPoint(x: 430, y: 725))
back.line(to: NSPoint(x: 485, y: 665))
back.line(to: NSPoint(x: 780, y: 665))
back.curve(to: NSPoint(x: 815, y: 630), controlPoint1: NSPoint(x: 800, y: 665), controlPoint2: NSPoint(x: 815, y: 650))
back.line(to: NSPoint(x: 815, y: 270))
back.close()
NSColor(calibratedRed: 0.93, green: 0.66, blue: 0.13, alpha: 1).setFill()
back.fill()

// Feuille blanche
NSColor(white: 0.97, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 260, y: 420, width: 505, height: 230), xRadius: 14, yRadius: 14).fill()

// Avant du dossier
let front = NSBezierPath(roundedRect: NSRect(x: 190, y: 250, width: 645, height: 360), xRadius: 34, yRadius: 34)
NSGradient(starting: NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.36, alpha: 1),
           ending: NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.20, alpha: 1))!.draw(in: front, angle: -90)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
