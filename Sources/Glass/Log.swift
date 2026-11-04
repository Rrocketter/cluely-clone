import os

enum Log {
    static let subsystem = "com.rrocketter.glass"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let audio = Logger(subsystem: subsystem, category: "audio")
    static let backend = Logger(subsystem: subsystem, category: "backend")
    static let overlay = Logger(subsystem: subsystem, category: "overlay")
    static let listen = Logger(subsystem: subsystem, category: "listen")
}
