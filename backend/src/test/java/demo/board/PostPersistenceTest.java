package demo.board;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.nio.file.Path;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.boot.WebApplicationType;
import org.springframework.boot.autoconfigure.jdbc.DataSourceProperties;
import org.springframework.boot.builder.SpringApplicationBuilder;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;
import org.springframework.context.ConfigurableApplicationContext;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.jdbc.core.JdbcTemplate;

class PostPersistenceTest {

    @TempDir
    Path databaseDirectory;

    @Test
    void 빈_저장소에서_첫_글을_작성하고_재시작해도_같은_ID와_내용을_조회한다() {
        Long id;
        try (var app = openBoard()) {
            var posts = app.getBean(PostRepository.class);
            assertThat(posts.findAllByOrderByIdDesc()).isEmpty();
            id = posts.saveAndFlush(new Post("첫 글", "보존할 내용", "작성자")).getId();
        }

        try (var app = openBoard()) {
            var posts = app.getBean(PostRepository.class);
            assertThat(posts.findAllByOrderByIdDesc()).extracting(Post::getId).containsExactly(id);

            Post restored = posts.findById(id).orElseThrow();
            assertThat(restored.getTitle()).isEqualTo("첫 글");
            assertThat(restored.getContent()).isEqualTo("보존할 내용");
            assertThat(restored.getAuthor()).isEqualTo("작성자");
            assertThat(restored.getCreatedAt()).isNotNull();

            Post next = posts.saveAndFlush(new Post("다음 글", "다른 내용", "작성자"));
            assertThat(next.getId()).isGreaterThan(id);
        }
    }

    @Test
    void 데이터베이스가_저장을_거부하면_기존_게시글만_남는다() {
        Long id;
        try (var app = openBoard()) {
            var posts = app.getBean(PostRepository.class);
            id = posts.saveAndFlush(new Post("이전 글", "보존할 내용", "작성자")).getId();
            app.getBean(JdbcTemplate.class).execute(
                    "alter table post add constraint reject_test_title check (title <> '실패할 글')");
            assertThatThrownBy(() -> posts.saveAndFlush(new Post("실패할 글", "저장되지 않을 내용", "작성자")))
                    .isInstanceOf(DataIntegrityViolationException.class);
            assertThat(posts.findAllByOrderByIdDesc()).extracting(Post::getId).containsExactly(id);
        }

        try (var app = openBoard()) {
            var posts = app.getBean(PostRepository.class);
            assertThat(posts.findAllByOrderByIdDesc()).extracting(Post::getId).containsExactly(id);
        }
    }

    @Test
    void 저장_경로가_비었거나_상대_경로이면_기동이_실패한다() {
        var context = new ApplicationContextRunner()
                .withPropertyValues("spring.profiles.active=persistence")
                .withBean(DataSourceProperties.class)
                .withUserConfiguration(PersistenceDataSource.class);

        for (String path : new String[] {"", "./board", databaseDirectory.resolve("board") + ";MODE=LEGACY"}) {
            context.withPropertyValues("BOARD_DB_PATH=" + path).run(app ->
                    assertThat(app.getStartupFailure())
                            .hasRootCauseMessage("BOARD_DB_PATH must be an absolute H2 database path without options."));
        }
    }

    private ConfigurableApplicationContext openBoard() {
        return new SpringApplicationBuilder(BoardApplication.class)
                .profiles("persistence")
                .web(WebApplicationType.NONE)
                .run("--BOARD_DB_PATH=" + databaseDirectory.resolve("board"));
    }
}
