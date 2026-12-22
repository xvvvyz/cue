# A new data folder belongs to root. It is given to bun, who then runs Cue.
[ "$(id -u)" = 0 ] || exec bun src/index.ts
mkdir -p /data && chown -R bun:bun /data
HOME=/home/bun exec setpriv --reuid=bun --regid=bun --init-groups bun src/index.ts
