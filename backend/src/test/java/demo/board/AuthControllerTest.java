package demo.board;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.mock.web.MockHttpSession;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.servlet.MockMvc;

@SpringBootTest
@AutoConfigureMockMvc(printOnlyOnFailure = false)
class AuthControllerTest {

    @DynamicPropertySource
    static void configureAccounts(DynamicPropertyRegistry properties) {
        TestAccounts.register(properties);
    }

    @Autowired
    MockMvc mvc;

    @Autowired
    PostRepository posts;

    @Test
    void 로그인은_세션을_교체하고_로그아웃은_세션을_무효화한다() throws Exception {
        MockHttpSession previous = new MockHttpSession();
        MockHttpSession active = (MockHttpSession) mvc.perform(
                        TestAccounts.login(TestAccounts.USER, TestAccounts.USER_PASSWORD).session(previous))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.username").value(TestAccounts.USER))
                .andExpect(jsonPath("$.role").value("USER"))
                .andReturn().getRequest().getSession(false);

        assertThat(previous.isInvalid()).isTrue();
        assertThat(active.getId()).isNotEqualTo(previous.getId());
        assertThat(active.getMaxInactiveInterval()).isEqualTo(1800);
        mvc.perform(get("/api/auth/me").session(active))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.role").value("USER"));
        mvc.perform(post("/api/auth/logout").session(active).header(AuthFilter.REQUEST_HEADER, "1"))
                .andExpect(status().isNoContent());
        assertThat(active.isInvalid()).isTrue();
        mvc.perform(get("/api/auth/me").session(active)).andExpect(status().isUnauthorized());
    }

    @Test
    void 잘못된_비밀번호와_비로그인_쓰기는_거부한다() throws Exception {
        mvc.perform(TestAccounts.login(TestAccounts.USER, UUID.randomUUID().toString()))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/posts").header(AuthFilter.REQUEST_HEADER, "1")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"title":"제목","content":"내용"}
                                """))
                .andExpect(status().isUnauthorized());
        mvc.perform(delete("/api/posts/1")).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/posts")).andExpect(status().isOk());
    }

    @Test
    void 쓰기_헤더가_없으면_세션이_있어도_거부한다() throws Exception {
        MockHttpSession session = TestAccounts.userSession(mvc);
        mvc.perform(post("/api/auth/logout").session(session)).andExpect(status().isForbidden());
        assertThat(session.isInvalid()).isFalse();
        mvc.perform(delete("/api/posts/1").session(session)).andExpect(status().isForbidden());
        mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON)
                        .content("{}"))
                .andExpect(status().isForbidden());
    }

    @Test
    void 요청_본문으로_작성자와_역할을_바꿀_수_없다() throws Exception {
        MockHttpSession user = TestAccounts.userSession(mvc);
        mvc.perform(post("/api/posts").session(user).header(AuthFilter.REQUEST_HEADER, "1")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"title":"새 글","content":"내용","author":"%s","role":"ADMIN"}
                                """.formatted(TestAccounts.ADMIN)))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.author").value(TestAccounts.USER));
        mvc.perform(get("/api/auth/me").session(user))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.role").value("USER"));
    }

    @Test
    void 관리자나_글의_소유자만_삭제할_수_있다() throws Exception {
        MockHttpSession user = TestAccounts.userSession(mvc);
        MockHttpSession admin = (MockHttpSession) mvc.perform(
                        TestAccounts.login(TestAccounts.ADMIN, TestAccounts.ADMIN_PASSWORD))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.role").value("ADMIN"))
                .andReturn().getRequest().getSession(false);

        Post adminPost = posts.save(new Post("관리자 글", "내용", TestAccounts.ADMIN));
        mvc.perform(delete("/api/posts/" + adminPost.getId()).session(user).header(AuthFilter.REQUEST_HEADER, "1"))
                .andExpect(status().isForbidden());
        assertThat(posts.existsById(adminPost.getId())).isTrue();

        Post userPost = posts.save(new Post("사용자 글", "내용", TestAccounts.USER));
        mvc.perform(delete("/api/posts/" + userPost.getId()).session(user).header(AuthFilter.REQUEST_HEADER, "1"))
                .andExpect(status().isNoContent());
        mvc.perform(delete("/api/posts/" + adminPost.getId()).session(admin).header(AuthFilter.REQUEST_HEADER, "1"))
                .andExpect(status().isNoContent());

        Post anotherUserPost = posts.save(new Post("다른 사용자 글", "내용", TestAccounts.USER));
        mvc.perform(delete("/api/posts/" + anotherUserPost.getId()).session(admin).header(AuthFilter.REQUEST_HEADER, "1"))
                .andExpect(status().isNoContent());
    }
}
