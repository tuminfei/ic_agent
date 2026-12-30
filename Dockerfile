ARG RUBY_VERSION=4.1.0
FROM ruby:${RUBY_VERSION}-bookworm AS base
WORKDIR /sdk
RUN apt-get update && apt-get install -y --no-install-recommends autoconf automake libtool pkg-config libffi-dev && rm -rf /var/lib/apt/lists/*

FROM base AS package
RUN gem install bundler -v 4.1.4 --no-document
COPY Gemfile ic_agent.gemspec README.md LICENSE.txt ./
COPY exe/ exe/
COPY lib/ lib/
COPY docs/protocol/public-canisters-1.9.json docs/protocol/public-canisters-1.9.json
COPY sig/ sig/
COPY Gemfile.lock ./
RUN gem build ic_agent.gemspec --output /sdk/ic_agent.gem

FROM base AS consumer
WORKDIR /consumer
COPY --from=package /sdk/ic_agent.gem .
RUN gem install ./ic_agent.gem --no-document
COPY test/install_check.rb .
CMD ["ruby", "install_check.rb", "--installed"]

FROM package AS development
ENV BUNDLE_FROZEN=true
RUN bundle _4.1.4_ install --jobs 3 --retry 2
COPY Rakefile .rspec ./
COPY spec/ spec/
COPY test/ test/
COPY bin/check-native bin/verify-offline bin/upstream-report bin/public-canister-diff bin/
COPY docs/protocol/upstream.json docs/protocol/upstream.json
CMD ["ruby", "bin/verify-offline"]
