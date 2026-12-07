package demo.board;

import org.springframework.boot.CommandLineRunner;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Profile;

@SpringBootApplication
public class BoardApplication {

    public static void main(String[] args) {
        SpringApplication.run(BoardApplication.class, args);
    }

    /** 메모리 모드에만 시연용 첫 글을 추가한다. */
    @Bean
    @Profile("!persistence")
    CommandLineRunner seed(PostRepository posts) {
        return args -> {
            if (posts.count() == 0) {
                posts.save(new Post("게시판에 오신 것을 환영합니다", "AI와 함께 일하는 시연용 게시판입니다.", "관리자"));
            }
        };
    }
}
