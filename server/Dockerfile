# Cue's server. The tests and the type check run first: if either fails, the
# image is not made and the container that is running stays as it was.
FROM oven/bun:1.4.5 AS checked
WORKDIR /cue
COPY package.json bun.lock ./
RUN bun install --frozen-lockfile
COPY tsconfig.json icon.png ./
COPY src src
COPY test test
RUN bun run check && NODE_ENV=test DATA_DIR=/tmp/test bun test

FROM oven/bun:1.4.5
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates tzdata \
  && rm -rf /var/lib/apt/lists/*
WORKDIR /cue
COPY package.json bun.lock ./
RUN bun install --frozen-lockfile --production
COPY icon.png ./
# From above, so that the checks have to pass.
COPY --from=checked /cue/src src
COPY start.sh ./
ENV NODE_ENV=production PORT=4050 DATA_DIR=/data
EXPOSE 4050
HEALTHCHECK --interval=30s --timeout=5s CMD bun -e "fetch('http://127.0.0.1:4050/health').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"
CMD ["sh", "start.sh"]
