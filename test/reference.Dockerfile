FROM ruby:3.4-bookworm
RUN gem install cbor -v 0.5.9.9 --no-document
WORKDIR /reference
COPY lib/ic_agent/cbor.rb lib/ic_agent/cbor.rb
COPY test/cbor_reference.rb test/cbor_reference.rb
CMD ["ruby", "test/cbor_reference.rb"]
