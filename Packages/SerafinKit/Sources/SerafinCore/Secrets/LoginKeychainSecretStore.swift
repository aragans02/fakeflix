#if targetEnvironment(macCatalyst)
    import Foundation
    import Security
    import os

    /// A ``SecretStore`` backed by the Mac's login keychain, for a copy of Fakeflix signed to run locally.
    ///
    /// ``KeychainSecretStore``'s kind of Keychain only opens for apps signed with a developer team, which a free,
    /// locally signed Mac app isn't. The login keychain is encrypted, stays on this Mac and isn't in iCloud Keychain.
    /// Mac Catalyst leaves its functions out of the SDK, though they're in the same system framework, so they're
    /// looked up by name. macOS asks the user before another app, or a new build of this one, reads an item.
    public struct LoginKeychainSecretStore: SecretStore {
        /// The service every item is saved under.
        public let service: String

        private static let logger = Logger(serafinCategory: "keychain")

        /// Creates a store.
        public init(service: String = AppData.name(Logger.serafinSubsystem)) {
            self.service = service
        }

        public func get(_ key: String) throws -> String? {
            let calls = try Calls.found()
            var length: UInt32 = 0
            var data: UnsafeMutableRawPointer?
            let status = calls.find(
                nil, UInt32(service.utf8.count), service, UInt32(key.utf8.count), key, &length, &data, nil)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw failure(status, "read") }
            defer { _ = calls.free(nil, data) }
            guard let data, let value = String(data: Data(bytes: data, count: Int(length)), encoding: .utf8) else {
                throw SerafinError.keychainDataCorrupt
            }
            return value
        }

        public func set(_ value: String, for key: String) throws {
            let calls = try Calls.found()
            try delete(key)
            let status = calls.add(
                nil, UInt32(service.utf8.count), service, UInt32(key.utf8.count), key, UInt32(value.utf8.count),
                value, nil)
            guard status == errSecSuccess else { throw failure(status, "write") }
        }

        public func delete(_ key: String) throws {
            let calls = try Calls.found()
            var item: Unmanaged<CFTypeRef>?
            let found = calls.find(
                nil, UInt32(service.utf8.count), service, UInt32(key.utf8.count), key, nil, nil, &item)
            if found == errSecItemNotFound { return }
            guard found == errSecSuccess, let item else { throw failure(found, "delete") }
            let status = calls.delete(item.takeRetainedValue())
            guard status == errSecSuccess else { throw failure(status, "delete") }
        }

        private func failure(_ status: OSStatus, _ operation: StaticString) -> SerafinError {
            Self.logger.error(
                "Login keychain \(operation, privacy: .public) failed: \(status, privacy: .public)")
            return .keychain(status: status)
        }

        /// The Security framework's login keychain functions.
        private struct Calls {
            typealias Find =
                @convention(c) (
                    CFTypeRef?, UInt32, UnsafePointer<CChar>?, UInt32, UnsafePointer<CChar>?,
                    UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
                    UnsafeMutablePointer<Unmanaged<CFTypeRef>?>?
                ) -> OSStatus
            typealias Add =
                @convention(c) (
                    CFTypeRef?, UInt32, UnsafePointer<CChar>?, UInt32, UnsafePointer<CChar>?, UInt32,
                    UnsafePointer<CChar>?, UnsafeMutablePointer<Unmanaged<CFTypeRef>?>?
                ) -> OSStatus
            typealias Delete = @convention(c) (CFTypeRef) -> OSStatus
            typealias Free = @convention(c) (CFTypeRef?, UnsafeMutableRawPointer?) -> OSStatus

            let find: Find
            let add: Add
            let delete: Delete
            let free: Free

            static func found() throws -> Calls {
                guard let library = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
                    let find = dlsym(library, "SecKeychainFindGenericPassword"),
                    let add = dlsym(library, "SecKeychainAddGenericPassword"),
                    let delete = dlsym(library, "SecKeychainItemDelete"),
                    let free = dlsym(library, "SecKeychainItemFreeContent")
                else { throw SerafinError.keychain(status: errSecUnimplemented) }
                return Calls(
                    find: unsafeBitCast(find, to: Find.self), add: unsafeBitCast(add, to: Add.self),
                    delete: unsafeBitCast(delete, to: Delete.self), free: unsafeBitCast(free, to: Free.self))
            }
        }
    }
#endif
