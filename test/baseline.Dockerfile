# Test-only Ruby 2.7.7 environment. Never publish this image.
FROM ruby:2.7.7-bullseye
WORKDIR /baseline
ENV BUNDLE_FROZEN=true
COPY Gemfile Gemfile.lock ic_agent.gemspec ./
COPY lib/ic_agent/version.rb lib/ic_agent/version.rb
COPY test/platform_lock.rb test/platform_lock.rb
# Only the manifests and version file are present during installation.
RUN git init -q && git add Gemfile Gemfile.lock ic_agent.gemspec lib/ic_agent/version.rb && \
    ruby test/platform_lock.rb && \
    gem install bundler --version 2.4.10 --no-document && \
    bundle _2.4.10_ install --jobs 3 --retry 2
COPY lib/ lib/
COPY spec/ spec/
COPY test/ test/
COPY docs/protocol/upstream.json docs/protocol/upstream.json
COPY bin/verify-offline bin/upstream-report bin/
COPY Rakefile .rspec ./
CMD ["ruby", "bin/verify-offline"]
