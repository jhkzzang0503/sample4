package demo.board;

import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;
import java.util.regex.Pattern;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;
import org.springframework.core.env.Environment;
import org.springframework.stereotype.Component;

@Component
class AuthAccounts {

    static final String USERNAME_PATTERN = "[A-Za-z0-9._-]{1,32}";
    private static final Pattern USERNAME = Pattern.compile(USERNAME_PATTERN);
    private static final int ITERATIONS = 600_000;
    private static final int HASH_BYTES = 32;
    private static final int MIN_SALT_BYTES = 16;

    enum Role { USER, ADMIN }

    record Account(String username, Role role) {}

    private record PasswordHash(byte[] salt, byte[] hash) {}

    private record Credential(Account account, PasswordHash passwordHash) {}

    private static final PasswordHash UNKNOWN_PASSWORD_HASH = new PasswordHash(
            new SecureRandom().generateSeed(MIN_SALT_BYTES), new byte[HASH_BYTES]);

    private final Map<String, Credential> credentials;

    AuthAccounts(Environment environment) {
        Map<String, Credential> configured = new HashMap<>();
        for (Role role : Role.values()) {
            String prefix = "BOARD_AUTH_" + role.name();
            String username = environment.getProperty(prefix + "_USERNAME");
            String passwordHash = environment.getProperty(prefix + "_PASSWORD_HASH");
            if (username == null && passwordHash == null) {
                continue;
            }
            if (username == null || !USERNAME.matcher(username).matches() || passwordHash == null) {
                throw new IllegalStateException("Invalid account configuration for " + prefix);
            }
            Credential credential = new Credential(new Account(username, role), parseHash(passwordHash, prefix));
            if (configured.putIfAbsent(username, credential) != null) {
                throw new IllegalStateException("Account usernames must be distinct");
            }
        }
        credentials = Map.copyOf(configured);
    }

    Account authenticate(String username, String password) {
        Credential credential = credentials.get(username);
        PasswordHash stored = credential == null ? UNKNOWN_PASSWORD_HASH : credential.passwordHash();
        PBEKeySpec spec = new PBEKeySpec(password.toCharArray(), stored.salt(), ITERATIONS, HASH_BYTES * 8);
        try {
            byte[] actual = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
            return MessageDigest.isEqual(stored.hash(), actual) && credential != null ? credential.account() : null;
        } catch (GeneralSecurityException exception) {
            throw new IllegalStateException("Password verification is unavailable", exception);
        } finally {
            spec.clearPassword();
        }
    }

    private static PasswordHash parseHash(String value, String prefix) {
        try {
            String[] parts = value.split(":", -1);
            if (parts.length == 2) {
                byte[] salt = Base64.getDecoder().decode(parts[0]);
                byte[] hash = Base64.getDecoder().decode(parts[1]);
                if (salt.length >= MIN_SALT_BYTES && hash.length == HASH_BYTES) {
                    return new PasswordHash(salt, hash);
                }
            }
        } catch (IllegalArgumentException ignored) {
            // The configuration value can contain credentials.
        }
        throw new IllegalStateException("Invalid password hash configuration for " + prefix);
    }
}
