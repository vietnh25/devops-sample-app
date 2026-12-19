# syntax=docker/dockerfile:1

# ---------- Stage 1: build ----------
FROM maven:3.10.0-eclipse-temurin-27 AS build
WORKDIR /workspace

# Tải dependency trước để tận dụng cache layer khi chỉ sửa code
COPY pom.xml .
RUN --mount=type=cache,target=/root/.m2 mvn -B -q dependency:go-offline

COPY src ./src
# Test đã chạy ở CI (job build-and-test), ở đây chỉ đóng gói
RUN --mount=type=cache,target=/root/.m2 mvn -B -q package -DskipTests

# Tách jar thành các layer (dependencies / spring-boot-loader / application)
# để lần build sau chỉ layer application thay đổi
RUN java -Djarmode=tools -jar target/app.jar extract --layers --launcher --destination /workspace/extracted

# ---------- Stage 2: runtime ----------
FROM eclipse-temurin:21-jre-noble

# Chạy bằng user không phải root
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --home-dir /app --shell /usr/sbin/nologin app

WORKDIR /app

COPY --from=build --chown=app:app /workspace/extracted/dependencies/ ./
COPY --from=build --chown=app:app /workspace/extracted/spring-boot-loader/ ./
COPY --from=build --chown=app:app /workspace/extracted/snapshot-dependencies/ ./
COPY --from=build --chown=app:app /workspace/extracted/application/ ./

# application.properties bind 127.0.0.1 cho mô hình VM + Nginx;
# trong container phải nghe 0.0.0.0 thì mới publish port được
ENV SERVER_ADDRESS=0.0.0.0 \
    JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75.0 -XX:+ExitOnOutOfMemoryError"

USER app
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=40s --retries=3 \
  CMD curl -fsS http://127.0.0.1:8080/actuator/health/liveness || exit 1

ENTRYPOINT ["java", "org.springframework.boot.loader.launch.JarLauncher"]
