# frozen_string_literal: true

require 'concurrent'
require 'faraday'
require 'json'
require 'pp'

module Clerk
  class JWKSCache
    # Bounds on a single JWKS load. Callers that need the keys reloaded wait
    # for the load in flight, so a load must never inherit the generated
    # default of retrying for up to an hour.
    FETCH_TIMEOUT_MS = 2_000
    FETCH_MAX_ELAPSED_MS = 2_000

    def initialize(lifetime)
      @lifetime = lifetime
      @jwks = nil
      @last_update = nil
      # Counts load attempts, so a caller that waited for a load can tell
      # another caller already loaded the keys it was about to load.
      @generation = 0
      # Guards @jwks, @last_update and @generation. Held only to read them or
      # to swap in a load's result, never during the HTTP call.
      @lock = Concurrent::ReadWriteLock.new
      # Lets one load run at a time. Readers keep using the cached keys while
      # it runs.
      @load_lock = Mutex.new
    end

    # Returns the cached keys as an array of JWK hashes with string keys.
    def fetch(sdk, force_refresh: false, kid_not_found: false)
      fetch_with_generation(sdk, force_refresh: force_refresh, kid_not_found: kid_not_found).first
    end

    # Returns the cached keys, the generation they belong to, and whether a
    # load ran (in this call or one it waited for) after the call began.
    #
    # Pass `kid_not_found: true` when a token names a kid the cached keys do not
    # contain. That refetches the keys, since an instance can publish several
    # signing keys and the one the token names may not have been cached yet.
    # Pass the generation of the keys that lacked the kid as `seen_generation`:
    # if another caller has loaded the keys since, those are returned instead
    # of loading them again, so concurrent misses share one load. A successful
    # load replaces the cached keys, so a key removed from the JWKS stops being
    # trusted.
    def fetch_with_generation(sdk, force_refresh: false, kid_not_found: false, seen_generation: nil)
      should_refresh, start_generation = @lock.with_read_lock do
        [
          @jwks.nil? || @last_update.nil? || force_refresh || kid_not_found ||
            (Time.now.to_i - @last_update > @lifetime),
          @generation
        ]
      end
      generation = seen_generation || start_generation

      if should_refresh
        @load_lock.synchronize do
          # Only the holder of @load_lock changes @generation, so it can be
          # read here without @lock.
          refresh(sdk) if @generation == generation
        end
      end

      @lock.with_read_lock do
        [@jwks, @generation, @generation != start_generation]
      end
    end

    private

    # Must be called with @load_lock held.
    def refresh(sdk)
      keys = load_keys(sdk)

      @lock.with_write_lock do
        @generation += 1

        # A failed load keeps the keys already cached, so a Backend API outage
        # or tokens with made-up kids cannot evict keys that still verify. It
        # leaves @last_update alone, so the next request tries again.
        unless keys.nil?
          @jwks = keys
          @last_update = Time.now.to_i
        end
      end
    end

    # Reads the keys from the raw response body rather than the generated
    # `Jwks` model, which has no `y` field: dropping it would leave every EC
    # (ES256) key unusable.
    #
    # A load that fails, including on a timeout or connection error, returns
    # nil, so the token fails verification rather than raising.
    def load_keys(sdk)
      response = sdk.jwks.get_jwks(retries: fetch_retries, timeout_ms: FETCH_TIMEOUT_MS)
      body = JSON.parse(response.raw_response.env.response_body)
      keys = body.is_a?(Hash) ? body['keys'] : nil
      return nil unless keys.is_a?(Array)

      keys.grep(Hash)
    rescue Clerk::Error, Clerk::Models::Errors::APIError, Faraday::Error, JSON::ParserError => _e
      nil
    end

    def fetch_retries
      Clerk::Utils::RetryConfig.new(
        backoff: Clerk::Utils::BackoffStrategy.new(
          exponent: 1.5,
          initial_interval: 250,
          max_elapsed_time: FETCH_MAX_ELAPSED_MS,
          max_interval: 1_000
        ),
        retry_connection_errors: true,
        strategy: 'backoff'
      )
    end
  end
end
