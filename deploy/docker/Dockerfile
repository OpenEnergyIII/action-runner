# Multi-stage Linux build for `acr` (Blood v0.0.30 + statically linked audited AWS-LC)
FROM debian:bookworm-slim AS builder

ARG BLOOD_VERSION=0.0.30

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl clang lld git \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL https://blood-lang.org/install.sh | sh -s -- --version "${BLOOD_VERSION}"
ENV PATH="/root/.blood/bin:${PATH}"

WORKDIR /src
COPY workspace.blood package.lock ./
COPY packages ./packages

RUN blood check && blood test && blood build acr_cli.main -o /out/acr

FROM gcr.io/distroless/cc-debian12:nonroot

COPY --from=builder /out/acr /usr/local/bin/acr
ENTRYPOINT ["/usr/local/bin/acr"]
CMD ["hub", "--config", "/etc/acr/acr.toml"]
