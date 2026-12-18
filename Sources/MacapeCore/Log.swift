import Foundation
import os

public enum MacapeLog {
    public static let engine = Logger(subsystem: "com.macape", category: "engine")

    public static func err(_ message: String) {
        FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    }
}
