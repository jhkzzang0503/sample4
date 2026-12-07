package demo.board;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestAttribute;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api/auth")
class AuthController {

    record LoginRequest(
            @NotBlank @Pattern(regexp = AuthAccounts.USERNAME_PATTERN) String username,
            @NotBlank @Size(max = 256) String password) {}

    private final AuthAccounts accounts;

    AuthController(AuthAccounts accounts) {
        this.accounts = accounts;
    }

    @PostMapping("/login")
    AuthAccounts.Account login(@Valid @RequestBody LoginRequest credentials, HttpServletRequest request) {
        AuthAccounts.Account account = accounts.authenticate(credentials.username(), credentials.password());
        if (account == null) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "로그인 정보가 올바르지 않습니다");
        }

        HttpSession previous = request.getSession(false);
        if (previous != null) {
            previous.invalidate();
        }
        HttpSession session = request.getSession(true);
        session.setMaxInactiveInterval(30 * 60);
        session.setAttribute(AuthFilter.ACCOUNT, account);
        return account;
    }

    @GetMapping("/me")
    AuthAccounts.Account me(@RequestAttribute(AuthFilter.ACCOUNT) AuthAccounts.Account account) {
        return account;
    }

    @PostMapping("/logout")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void logout(HttpServletRequest request) {
        HttpSession session = request.getSession(false);
        if (session != null) {
            session.invalidate();
        }
    }
}
