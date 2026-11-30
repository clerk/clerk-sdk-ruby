# frozen_string_literal: true

require 'concurrent'
require 'json'
require 'pp'

module Clerk
  class JWKSCache
    # How long a JWKS load keeps retrying. Callers that need the keys reloaded
    # wait for the load in flight, so a load must never inherit the generated
    # default of retrying for up to an hour. Each attempt uses the SDK's
    # `timeout_ms`: the Rack middleware cannot set one, so a shorter limit here
    # would sign users out whenever the JWKS endpoint is slow but working.
    FETCH_MAX_ELAPSED_MS = 2_000

    # Seconds to wait after a failed load before trying again while there are
    # cached keys to fall back on. Without it, every request during a Backend
    # API outage would wait on a load that is likely to fail too.
    LOAD_RETRY_COOLDOWN = 30

    # Minimum seconds between loads triggered by a kid the cached keys lack.
    # Anyone can send a token with a made-up kid, so without it each such
    # request would call the Backend API. A new signing key that is not yet
    # cached is still picked up within this interval.
    KID_MISS_REFETCH_INTERVAL = 5

    def initialize(lifetime)
      @lifetime = lifetime
      @jwks = nil
      @last_update = nil
      @last_failure = nil
      @last_attempt = nil
      # Counts load attempts, so a caller that waited for a load can tell
      # another caller already loaded the keys it was about to load.
      @generation = 0
      # Guards @jwks, @last_update, @last_failure, @last_attempt and
      # @generation. Held only to read them or to swap in a load's result,
      # never during the HTTP call.
      @lock = Concurrent::ReadWriteLock.new
      # Lets one load run at a time. Readers keep using the cached keys while
      # it runs.
      @load_lock = Mutex.new
    end

    # Returns the cached keys as an array of JWK hashes with string keys, or
    # nil if none could be loaded. They are loaded as for #find; pass
    # `kid_not_found: true` to load them even while they are fresh, at most
    # once every KID_MISS_REFETCH_INTERVAL seconds.
    def fetch(sdk, force_refresh: false, kid_not_found: false)
      keys, generation, cooling_down, expired, attempted_recently = state
      return keys if keys && !force_refresh && (cooling_down || (kid_not_found ? attempted_recently : !expired))

      keys, loaded = reload(sdk, generation)
      keys if loaded || !force_refresh
    end

    # Returns the JWK (a hash with string keys) whose kid matches, or nil.
    #
    # The keys are loaded when none are cached, when they are past their
    # lifetime, or when they lack the kid, since an instance can publish a new
    # signing key at any time. A missing kid loads them at most once every
    # KID_MISS_REFETCH_INTERVAL seconds. Concurrent callers share one load.
    # A successful load replaces the cached keys, so a key removed from the
    # JWKS stops being trusted. For LOAD_RETRY_COOLDOWN seconds after a failed
    # load, the cached keys are used as they are.
    #
    # With `force_refresh`, a failed load returns nil instead of the cached
    # key: callers force a refresh to make sure a removed key stops verifying.
    def find(sdk, kid, force_refresh: false)
      keys, generation, cooling_down, expired, attempted_recently = state
      jwk = keys&.find { |key| key['kid'] == kid }
      return jwk if keys && !force_refresh && (cooling_down || (jwk ? !expired : attempted_recently))

      keys, loaded = reload(sdk, generation)
      keys&.find { |key| key['kid'] == kid } if loaded || !force_refresh
    end

    private

    # Returns the cached keys, their generation, whether a failed load is
    # still cooling down, whether the keys are past their lifetime, and
    # whether a load was attempted within KID_MISS_REFETCH_INTERVAL.
    def state
      @lock.with_read_lock do
        now = Time.now.to_i
        [
          @jwks,
          @generation,
          !@last_failure.nil? && now - @last_failure < LOAD_RETRY_COOLDOWN,
          @last_update.nil? || now - @last_update > @lifetime,
          !@last_attempt.nil? && now - @last_attempt < KID_MISS_REFETCH_INTERVAL
        ]
      end
    end

    # Loads the keys unless another caller loaded them after `generation`
    # was read, then returns the cached keys and whether that load
    # succeeded. Concurrent callers share one load.
    def reload(sdk, generation)
      @load_lock.synchronize do
        # Only the holder of @load_lock changes @generation, so it can be
        # read here without @lock.
        refresh(sdk) if @generation == generation
      end

      # A successful load clears @last_failure and a failed one sets it.
      @lock.with_read_lock { [@jwks, @last_failure.nil?] }
    end

    # Must be called with @load_lock held.
    def refresh(sdk)
      keys = load_keys(sdk)
    ensure
      # Runs even when the load is interrupted, for example by a request
      # timeout, so the attempt is always recorded: otherwise the cooldown
      # never starts and every later request starts another hanging load.
      @lock.with_write_lock do
        @generation += 1
        now = Time.now.to_i
        @last_attempt = now

        # A failed load keeps the keys already cached, so a Backend API outage
        # or tokens with made-up kids cannot evict keys that still verify.
        if keys.nil?
          @last_failure = now
        else
          @jwks = keys
          @last_update = now
          @last_failure = nil
        end
      end
    end

    # Reads the keys from the raw response body rather than the generated
    # `Jwks` model, which has no `y` field: dropping it would leave every EC
    # (ES256) key unusable.
    #
    # A load that fails for any reason returns nil, so the token fails
    # verification rather than raising. That includes timeouts, connection
    # errors, malformed bodies, and the RuntimeError the generated client
    # raises when a request timeout interrupts the HTTP call.
    def load_keys(sdk)
      response = sdk.jwks.get_jwks(retries: fetch_retries)
      body = JSON.parse(response.raw_response.env.response_body)
      keys = body.is_a?(Hash) ? body['keys'] : nil
      return nil unless keys.is_a?(Array)

      keys.grep(Hash)
    rescue StandardError => _e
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
