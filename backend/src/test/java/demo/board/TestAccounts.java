package demo.board;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.UUID;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;
import org.springframework.http.MediaType;
import org.springframework.mock.web.MockHttpSession;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;

final class TestAccounts {

    static final String USER = "board-writer";
    static final String ADMIN = "board-moderator";
    static final String USER_PASSWORD = UUID.randomUUID().toString();
    static final String ADMIN_PASSWORD = UUID.randomUUID().toString();
    private static final String USER_HASH = hash(USER_PASSWORD);
    private static final String ADMIN_HASH = hash(ADMIN_PASSWORD);

    private TestAccounts() {}

    static void register(DynamicPropertyRegistry properties) {
        properties.add("BOARD_AUTH_USER_USERNAME", () -> USER);
        properties.add("BOARD_AUTH_USER_PASSWORD_HASH", () -> USER_HASH);
        properties.add("BOARD_AUTH_ADMIN_USERNAME", () -> ADMIN);
        properties.add("BOARD_AUTH_ADMIN_PASSWORD_HASH", () -> ADMIN_HASH);
    }

    static MockHttpSession userSession(MockMvc mvc) throws Exception {
        return (MockHttpSession) mvc.perform(login(USER, USER_PASSWORD))
                .andExpect(status().isOk()).andReturn().getRequest().getSession(false);
    }

    static MockHttpServletRequestBuilder login(String username, String password) {
        return post("/api/auth/login").header(AuthFilter.REQUEST_HEADER, "1")
                .contentType(MediaType.APPLICATION_JSON)
                .content("""
                        {"username":"%s","password":"%s","role":"ADMIN"}
                        """.formatted(username, password));
    }

    private static String hash(String password) {
        byte[] salt = new SecureRandom().generateSeed(16);
        PBEKeySpec spec = new PBEKeySpec(password.toCharArray(), salt, 600_000, 256);
        try {
            byte[] key = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
            return Base64.getEncoder().encodeToString(salt) + ":" + Base64.getEncoder().encodeToString(key);
        } catch (GeneralSecurityException exception) {
            throw new IllegalStateException(exception);
        } finally {
            spec.clearPassword();
        }
    }
}
