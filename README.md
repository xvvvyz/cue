# Cue

Cue plans your meals, workouts and sleep, then tells you what to do now. A server
you host and an iPhone app, [on TestFlight](https://testflight.apple.com/join/qGTGgtZ4).

## Server Setup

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
