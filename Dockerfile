
FROM ubuntu:22.04

# 1. Install system dependencies as root
USER root

RUN apt-get update && \
    apt-get install -y cowsay fortune-mod netcat-openbsd \
    && rm -rf /var/lib/apt/lists/*

# 2. Add cowsay and fortune to PATH
ENV PATH="/usr/games:${PATH}"

# 3. Create non-root user
RUN useradd -m -u 10001 appuser

# 4. Create application directory
WORKDIR /app

# 5. Copy application script
COPY wisecow.sh .

# 6. Create writable directory for FIFO
RUN touch /app/response && \
    chown -R appuser:appuser /app &&\
    chmod +x /app/wisecow.sh

# 7. Switch to non-root user
USER appuser

# 8. Application port
EXPOSE 4499

# 9. Start application
CMD ["./wisecow.sh"]

