package demo.board;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.servlet.http.HttpSession;
import java.io.IOException;
import org.springframework.http.HttpMethod;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.util.UrlPathHelper;

@Component
class AuthFilter extends OncePerRequestFilter {

    static final String ACCOUNT = "demo.board.AuthFilter.account";
    static final String REQUEST_HEADER = "X-Board-Request";

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        String path = UrlPathHelper.defaultInstance.getPathWithinApplication(request);
        boolean authPath = path.startsWith("/api/auth/");
        boolean authStatus = path.equals("/api/auth/me");
        String method = request.getMethod();
        boolean mutation = HttpMethod.POST.matches(method) || HttpMethod.DELETE.matches(method)
                || HttpMethod.PUT.matches(method) || HttpMethod.PATCH.matches(method);
        boolean postMutation = mutation && (path.equals("/api/posts") || path.startsWith("/api/posts/"));
        if (authPath) {
            response.setHeader("Cache-Control", "no-store");
        }
        if (authStatus || postMutation) {
            HttpSession session = request.getSession(false);
            Object account = session == null ? null : session.getAttribute(ACCOUNT);
            if (!(account instanceof AuthAccounts.Account)) {
                response.sendError(HttpServletResponse.SC_UNAUTHORIZED);
                return;
            }
            request.setAttribute(ACCOUNT, account);
        }
        if (mutation && !"1".equals(request.getHeader(REQUEST_HEADER))) {
            response.sendError(HttpServletResponse.SC_FORBIDDEN);
            return;
        }
        chain.doFilter(request, response);
    }
}
