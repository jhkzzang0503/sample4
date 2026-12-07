package demo.board;

import jakarta.validation.Valid;
import java.util.List;
import java.util.Map;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestAttribute;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api/posts")
public class PostController {

    private final PostRepository posts;

    public PostController(PostRepository posts) {
        this.posts = posts;
    }

    /** 목록. 페이지 나누기는 일부러 없다 — 시연 이슈로 남겨 둔다. */
    @GetMapping
    public List<Post> list() {
        return posts.findAllByOrderByIdDesc();
    }

    /** 전체 글 수. */
    @GetMapping("/count")
    public Map<String, Long> count() {
        return Map.of("count", posts.count());
    }

    @GetMapping("/{id}")
    public Post get(@PathVariable Long id) {
        return posts.findById(id).orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "글이 없습니다"));
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public Post create(@Valid @RequestBody PostRequest req,
            @RequestAttribute(AuthFilter.ACCOUNT) AuthAccounts.Account account) {
        return posts.save(new Post(req.title().strip(), req.content(), account.username()));
    }

    @DeleteMapping("/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void delete(@PathVariable Long id,
            @RequestAttribute(AuthFilter.ACCOUNT) AuthAccounts.Account account) {
        Post post = get(id);
        if (account.role() != AuthAccounts.Role.ADMIN && !account.username().equals(post.getAuthor())) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "글을 삭제할 권한이 없습니다");
        }
        posts.delete(post);
    }
}
