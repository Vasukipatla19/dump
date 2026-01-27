# Stage 1: Build the fid-exporter Go application
FROM --platform=$BUILDPLATFORM cgr.dev/chainguard/wolfi-base:latest AS builder
ARG TARGETOS
ARG TARGETARCH

WORKDIR /opt/fidexporter

# Install build dependencies (Wolfi uses apk like Alpine)
RUN apk update && apk upgrade --no-cache && \
    apk add --no-cache git build-base go

# Copy go.mod, go.sum and download dependencies
COPY go.mod go.sum ./
RUN go mod download

# Copy source files
COPY . .

# Build the Go binary with optimizations (strip debug info, remove file paths)
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -mod=mod -a -installsuffix cgo \
    -ldflags="-s -w" \
    -trimpath \
    -o ldap_exporter

# Build supercronic from source to avoid CVEs in pre-compiled binaries
RUN git clone --depth 1 https://github.com/aptible/supercronic.git /tmp/supercronic && \
    cd /tmp/supercronic && \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -ldflags="-s -w" -trimpath -o /tmp/supercronic-binary && \
    chmod +x /tmp/supercronic-binary

FROM fluent/fluentd:v1.19.0-debian-2.1 AS initial
USER root 
RUN apt-get update && \
    apt-get upgrade -y && \
    apt-get purge libpam-modules libpam-modules-bin libpam-runtime libpam0g util-linux login --allow-remove-essential -y  && \
    apt-get autoremove -y && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

FROM scratch AS newbase
COPY --from=initial / /

# Stage 2: Set up Fluentd with the gems
# Using unified multi-arch Fluentd 1.19 Debian image
FROM newbase

# Switch to root to install packages
USER root

# Set up complete directory structure first
RUN mkdir -p /fluentd/etc \
            /fluentd/plugins \
            /fluentd/log \
            /fluentd/bin \
            /fluentd/cronjobs \
            /var/run/fluentd && \
    touch /fluentd/log/fluentd.log

# Copy Gemfile
COPY Gemfile /fluentd/
WORKDIR /fluentd

# Install gems with aggressive optimization
# Install runtime deps + build deps, install gems, then remove build deps - all in ONE layer
RUN apt-get update && \
    # Runtime dependencies (keep these)
    apt-get install -y --no-install-recommends \
        curl \
        ca-certificates \
        procps \
        netcat-openbsd \
        figlet && \
    # Build dependencies (temporary - will remove)
    apt-get install -y --no-install-recommends \
        build-essential \
        ruby-dev \
        libgmp-dev && \
    apt-get upgrade -y && \
    # Install gems
    gem install bundler && \
    bundle config set without 'development test' && \
    bundle install && \
    # SAFE AGGRESSIVE CLEANUP - Remove unnecessary files carefully
    gem sources --clear-all && \
    # Remove gem caches (safe - just .gem files)
    rm -rf /usr/local/bundle/cache/*.gem \
           /fluentd/vendor/bundle/ruby/*/cache/*.gem \
           /usr/lib/ruby/gems/*/cache/*.gem \
           /root/.bundle \
           /root/.gem && \
    # Remove .git directories from bundled gems
    find /fluentd/vendor/bundle/ruby/*/bundler/gems -name ".git" -type d -exec rm -rf {} + 2>/dev/null || true && \
    # Remove documentation and test files (safer approach with -prune)
    find /fluentd/vendor/bundle -depth -type d \( -name "test" -o -name "spec" -o -name "doc" -o -name "example" -o -name "examples" \) -prune -exec rm -rf {} + 2>/dev/null || true && \
    # Remove specific file types
    find /fluentd/vendor/bundle \( -name "*.md" -o -name "*.c" -o -name "*.o" -o -name "*.h" \) -delete 2>/dev/null || true && \
    # Remove build dependencies (no longer needed)
    apt-get purge -y --auto-remove \
        build-essential \
        ruby-dev \
        libgmp-dev && \
    # Final apt cleanup
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* \
           /var/cache/apt/archives/* \
           /tmp/* \
           /var/tmp/*

# Ensure Fluentd can resolve the Splunk HEC output plugin by conventional name `splunk_hec`
# by adding a compatibility loader into the installed gem directory.
RUN ruby - <<'RUBY'
  require "rubygems"
  require "fileutils"

  # Splunk HEC radiant plugin loader
  splunk_spec = Gem::Specification.find_by_name("fluent-plugin-splunk-hec-radiant")
  splunk_dir  = File.join(splunk_spec.gem_dir, "lib", "fluent", "plugin")
  FileUtils.mkdir_p(splunk_dir)

  File.write(File.join(splunk_dir, "out_splunk_hec.rb"), <<~CODE)
    # frozen_string_literal: true

    # Compatibility loader so Fluentd can load the radiant plugin using:
    #   @type splunk_hec
    # which internally requires:
    #   fluent/plugin/out_splunk_hec
    #
    # The implementation lives in:
    #   fluent/plugin/out_splunk_hec_radiant
    require "fluent/plugin/out_splunk_hec_radiant"
  CODE

  # Sumo Logic radiant plugin loader
  sumo_spec = Gem::Specification.find_by_name("fluent-plugin-sumologic-radiant")
  sumo_dir  = File.join(sumo_spec.gem_dir, "lib", "fluent", "plugin")
  FileUtils.mkdir_p(sumo_dir)

  File.write(File.join(sumo_dir, "out_sumologic.rb"), <<~CODE)
    # frozen_string_literal: true

    # Compatibility loader so Fluentd can load the radiant plugin using:
    #   @type sumologic
    # which internally requires:
    #   fluent/plugin/out_sumologic
    #
    # The implementation lives in:
    #   fluent/plugin/out_sumologic_radiant
    require "fluent/plugin/out_sumologic_radiant"
  CODE
RUBY

# Copy the Go binary from builder stage and set permissions
COPY --from=builder /opt/fidexporter/ldap_exporter /usr/local/bin/
# RUN chmod +x /usr/local/bin/ldap_exporter

# Copy all scripts to /fluentd/bin
COPY entry.sh run.sh metrics_push.sh push_metrics.sh fluentd_reloader.sh /fluentd/bin/

# Create backward compatibility symlink for Kubernetes deployments
RUN mkdir -p /opt/fidexporter && \
    ln -s /fluentd/bin/entry.sh /opt/fidexporter/entry.sh

# Copy supercronic binary built from source (CVE-free with latest Go)
COPY --from=builder /tmp/supercronic-binary /fluentd/bin/supercronic


# Create default logging configuration if none exists
RUN echo '<system>\n\
  log_level info\n\
  <log>\n\
    format json\n\
    time_format %Y-%m-%d %H:%M:%S\n\
  </log>\n\
</system>' > /fluentd/etc/system.conf



# Set all permissions and ownership
RUN chmod -R 755 /fluentd/bin /fluentd/etc /fluentd/plugins /var/run/fluentd && \
    chmod -R 777 /fluentd/log && \
    chmod -R 755 /fluentd/cronjobs && \
    chown -R fluent:fluent /fluentd /var/run/fluentd

# Expose ports
# - 9095: LDAP exporter metrics
# - 24224: Fluentd forward
# - 24231: Fluentd metrics
EXPOSE 9095 24224 24231

# Health check
HEALTHCHECK --interval=30s --timeout=30s --start-period=5s --retries=3 \
    CMD curl -f http://localhost:9095/metrics || exit 1

# Set environment variables
ENV FLUENTD_CONF="fluent.conf" \
    FLUENTD_OPT="" \
    FLUENTD_LOG_PATH="/fluentd/log/fluentd.log" \
    PATH="/fluentd/bin:/fluentd/vendor/bundle/ruby/3.3.0/bin:${PATH}"

# Set GEM_PATH (Fluentd 1.19-debian uses Ruby 3.3.x)
ENV GEM_PATH="/fluentd/vendor/bundle/ruby/3.3.0:/usr/lib/ruby/gems/3.3.0"

# Switch back to fluent user
USER fluent

# Start the application
ENTRYPOINT ["tini", "--", "/fluentd/bin/entry.sh"]
