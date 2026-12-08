#if os(macOS)
    import Foundation
    import LocalAuthentication
    import Security

    /// The Keychain items a Mac build before #103 saved, read once without any prompt to move them
    /// into `FileCredentialsStore`.
    ///
    /// Those builds tried the data protection keychain first and fell back to the login keychain
    /// (#61), so both are read. The login keychain asks for the password when the item was saved
    /// by a build with another code signature, which is the prompt the owner wants gone; every
    /// call here turns all user interaction off, so such an item reads as missing and stays where
    /// it is (the user signs in again).
    public struct LegacyKeychainCredentials: LegacyCredentialsSource {
        public let service: String

        /// The app's own service. An isolated run (#74) passes no legacy source at all, so it
        /// never looks in the Keychain.
        public init(service: String = KeychainCredentialsStore.appService) {
            self.service = service
        }

        public func readWithoutPrompt() -> LegacyCredentials {
            withoutInteraction {
                LegacyCredentials(
                    token: read(KeychainCredentialsStore.tokenAccount).map(PlexToken.init),
                    clientIdentifier: read(KeychainCredentialsStore.clientIdentifierAccount))
            }
        }

        public func remove(token: Bool, clientIdentifier: Bool) {
            withoutInteraction {
                if token { delete(KeychainCredentialsStore.tokenAccount) }
                if clientIdentifier { delete(KeychainCredentialsStore.clientIdentifierAccount) }
            }
        }

        // MARK: Keychain calls

        private func query(_ account: String, modern: Bool) -> [CFString: Any] {
            // An LAContext that may not interact: an item that needs authentication fails
            // instead of asking (Apple's replacement for kSecUseAuthenticationUIFail).
            let context = LAContext()
            context.interactionNotAllowed = true
            return [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: account,
                kSecUseDataProtectionKeychain: modern,
                kSecUseAuthenticationContext: context,
            ]
        }

        /// The value from the data protection keychain, else the login keychain; `nil` for
        /// anything that isn't a clean read, including an item that would have needed a prompt.
        private func read(_ account: String) -> String? {
            for modern in [true, false] {
                var query = query(account, modern: modern)
                query[kSecReturnData] = true
                query[kSecMatchLimit] = kSecMatchLimitOne
                // Skips, silently, any item that would need to show UI to be read.
                query[kSecUseAuthenticationUI] = kSecUseAuthenticationUISkip
                var result: CFTypeRef?
                if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                    let data = result as? Data, let value = String(data: data, encoding: .utf8)
                {
                    return value
                }
            }
            return nil
        }

        private func delete(_ account: String) {
            for modern in [true, false] {
                _ = SecItemDelete(query(account, modern: modern) as CFDictionary)
            }
        }

        /// Runs `body` with the login keychain's own prompts turned off for the process, and turns
        /// them back on after. The login keychain's access-control prompt ("wants to use your
        /// confidential information") predates LAContext, so this is the switch that reliably
        /// stops it.
        private func withoutInteraction<T>(_ body: () -> T) -> T {
            let ui: any LoginKeychainInteraction = DeprecatedLoginKeychainInteraction()
            ui.setAllowed(false)
            defer { ui.setAllowed(true) }
            return body()
        }
    }

    /// A seam for `SecKeychainSetUserInteractionAllowed`, deprecated since macOS 10.10 with no
    /// replacement for the login keychain. Calling it through a protocol keeps the deprecation
    /// warning, which the build treats as an error, out of the call site; the deprecated function
    /// is still the only way to stop the login keychain's own prompt (#103).
    private protocol LoginKeychainInteraction {
        func setAllowed(_ allowed: Bool)
    }

    private struct DeprecatedLoginKeychainInteraction: LoginKeychainInteraction {
        @available(macOS, deprecated: 10.10)
        func setAllowed(_ allowed: Bool) {
            _ = SecKeychainSetUserInteractionAllowed(allowed)
        }
    }
#endif
