import os

/// Unified-log channels. Every way a stack can lose a member is logged with the
/// reason, so "my stack came apart" can be answered from the log afterwards:
/// `/usr/bin/log show --last 1h --info --predicate 'subsystem == "com.jaimeortega.app"'`
/// Never log window titles.
enum Log {
    static let stacks = Logger(subsystem: "com.jaimeortega.app", category: "stacks")
    static let hotkeys = Logger(subsystem: "com.jaimeortega.app", category: "hotkeys")
}
