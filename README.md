# Cue

One thing at a time, to eat, train and sleep well. A server you host and an
iPhone app.

![Three screens of Cue: a squat session, dinner with exact amounts, and winding down](docs/cue.webp)

## Setup

```yaml
# compose.yml
services:
  cue:
    image: ghcr.io/xvvvyz/cue
    restart: unless-stopped
    ports: ["4050:4050"]
    environment:
      CLAUDE_CODE_OAUTH_TOKEN: # from `claude setup-token`
    volumes: ["./data:/data"]
```

```sh
docker compose up -d                                 # start
docker compose exec cue bun src/pair.ts              # a code, if you lost your phone
docker compose exec cue bun src/pair.ts list
docker compose exec cue bun src/pair.ts remove <id>
docker compose pull && docker compose up -d          # update
```

## Development

```sh
cd server && bun i && bun dev    # bun test
open ios/Cue.xcodeproj           # cd ios && swift test
```

[MIT](LICENSE)
