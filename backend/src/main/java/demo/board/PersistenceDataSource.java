package demo.board;

import java.nio.file.Path;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.jdbc.DataSourceProperties;
import org.springframework.boot.autoconfigure.jdbc.JdbcConnectionDetails;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;

@Configuration(proxyBeanMethods = false)
@Profile("persistence")
class PersistenceDataSource {

    @Bean
    JdbcConnectionDetails persistenceConnection(
            @Value("${BOARD_DB_PATH:}") String path, DataSourceProperties properties) {
        if (path.isBlank() || path.contains(";") || !Path.of(path).isAbsolute()) {
            throw new IllegalArgumentException("BOARD_DB_PATH must be an absolute H2 database path without options.");
        }

        return new JdbcConnectionDetails() {
            @Override
            public String getJdbcUrl() {
                return "jdbc:h2:file:" + path;
            }

            @Override
            public String getUsername() {
                return properties.getUsername();
            }

            @Override
            public String getPassword() {
                return properties.getPassword();
            }
        };
    }
}
