# Cube for Render (or any container host).
#
# The official image already contains the server; all this adds is the model.
# Config and credentials stay in the environment — nothing secret is baked into
# the image, so the same image is safe to run locally and in production.

FROM cubejs/cube:latest

WORKDIR /cube/conf

COPY cube.js ./cube.js
COPY model ./model

# Render sets PORT; Cube reads CUBEJS_PORT.
ENV CUBEJS_PORT=4000
EXPOSE 4000

# Health: Cube serves /readyz once the model has compiled and the database
# connection is live. A model that fails to compile leaves the server up but not
# ready, which is exactly the distinction a deploy check needs.
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
    CMD wget -qO- http://localhost:4000/readyz || exit 1
