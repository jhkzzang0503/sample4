package demo.board;

import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.transaction.TransactionException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestControllerAdvice;

@RestControllerAdvice(assignableTypes = PostController.class)
class PostPersistenceErrors {

    private static final Logger LOG = LoggerFactory.getLogger(PostPersistenceErrors.class);

    record ErrorResponse(String message, String correlationId) {}

    @ExceptionHandler({DataAccessException.class, TransactionException.class})
    @ResponseStatus(HttpStatus.INTERNAL_SERVER_ERROR)
    ErrorResponse unavailable(RuntimeException error) {
        String correlationId = UUID.randomUUID().toString();
        LOG.error("Post persistence failed: correlationId={} type={}", correlationId, error.getClass().getSimpleName());
        return new ErrorResponse("요청을 처리할 수 없습니다", correlationId);
    }
}
