FROM elixir:1.20.5-otp-28-slim

RUN apt-get update && apt-get install -y --no-install-recommends build-essential ca-certificates git \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod MIX_HOME=/opt/mix HEX_HOME=/opt/hex

RUN mix local.hex --force && mix local.rebar --force
COPY mix.exs mix.lock ./
RUN mix deps.get --only prod
COPY config/config.exs config/prod.exs config/
RUN mix deps.compile
RUN mix assets.setup
COPY priv priv
COPY lib lib
COPY assets assets
RUN mix assets.deploy
COPY config/runtime.exs config/

RUN useradd --system --create-home app && mkdir /app/tmp && chown -R app:app /app
ENV TMPDIR=/app/tmp
USER app
CMD ["mix", "phx.server"]
