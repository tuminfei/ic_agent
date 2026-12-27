ARG RUBY_VERSION=4.1.0
FROM ruby:${RUBY_VERSION}-bookworm AS base
WORKDIR /sdk
RUN apt-get update && apt-get install -y --no-install-recommends autoconf automake libtool pkg-config libffi-dev && rm -rf /var/lib/apt/lists/*

FROM base AS resolver
RUN gem install bundler -v 4.0.3 --no-document
COPY Gemfile ic_agent.gemspec README.md LICENSE.txt ./
COPY lib/ lib/
COPY sig/ sig/
RUN bundle _4.0.3_ lock --add-platform ruby x86_64-linux aarch64-linux arm64-darwin

FROM resolver AS package
RUN gem build ic_agent.gemspec --output /sdk/ic_agent.gem

FROM base AS consumer
WORKDIR /consumer
COPY --from=package /sdk/ic_agent.gem .
RUN gem install ./ic_agent.gem --no-document
COPY test/install_check.rb .
CMD ["ruby", "install_check.rb", "--installed"]

FROM package AS development
ENV BUNDLE_FROZEN=true
RUN bundle _4.0.3_ install --jobs 3 --retry 2
COPY Rakefile .rspec ./
COPY spec/ spec/
COPY test/ test/
COPY bin/verify-offline bin/upstream-report bin/
COPY docs/protocol/upstream.json docs/protocol/upstream.json
CMD ["ruby", "bin/verify-offline"]
