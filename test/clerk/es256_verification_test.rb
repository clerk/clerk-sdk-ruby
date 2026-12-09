# frozen_string_literal: true

require 'base64'
require 'faraday'
require 'faraday/adapter/test'
require 'json'
require 'jwt'
require 'minitest/autorun'
require 'openssl'
require 'securerandom'
require_relative '../../lib/clerk'

# Session tokens may be signed with the instance's RSA key (RS256, kid
# `ins_<id>`) or its EC P-256 key (ES256, composite kid `ins_<id>:<key id>`).
# The key, not the token header, decides which algorithm can verify.
class Es256VerificationTest < Minitest::Test
  RSA_KID = 'ins_test'
  EC_KID = 'ins_test:ik_test'

  # Like rack-timeout's exception, it is not a StandardError, so a request
  # timeout can interrupt a JWKS load past `rescue => e` clauses.
  class RequestTimeout < Exception; end # rubocop:disable Lint/InheritException

  def setup
    @rsa_key = OpenSSL::PKey::RSA.generate(3072)
    @ec_key = OpenSSL::PKey::EC.generate('prime256v1')
    @rsa_jwk = JWT::JWK.new(@rsa_key, {kid: RSA_KID, alg: 'RS256', use: 'sig'}).export
    @ec_jwk = JWT::JWK.new(@ec_key, {kid: EC_KID, alg: 'ES256', use: 'sig'}).export
  end

  def test_es256_token_verifies_against_ec_jwk_with_composite_kid
    sdk, fetches = build_sdk([@rsa_jwk, @ec_jwk])

    claims = sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))

    assert_equal 'user_test', claims['sub']
    assert_equal 1, fetches.size
  end

  def test_rs256_token_still_verifies
    sdk, = build_sdk([@rsa_jwk, @ec_jwk])

    claims = sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))

    assert_equal 'user_test', claims['sub']
  end

  # Instances sign with 2048-bit RSA keys today and are moving to 3072-bit
  # keys, so tokens signed with either size must verify against the JWKS.
  [2048, 3072].each do |bits|
    define_method(:"test_rs256_token_verifies_with_#{bits}_bit_rsa_key") do
      rsa_key = OpenSSL::PKey::RSA.generate(bits)
      sdk, fetches = build_sdk([JWT::JWK.new(rsa_key, {kid: RSA_KID, alg: 'RS256', use: 'sig'}).export])

      claims = sdk.verify_token(sign(rsa_key, 'RS256', RSA_KID))

      assert_equal 'user_test', claims['sub']
      assert_equal 1, fetches.size
    end
  end

  def test_es256_token_with_rsa_key_kid_is_rejected
    sdk, = build_sdk([@rsa_jwk, @ec_jwk])

    assert_raises(JWT::IncorrectAlgorithm) do
      sdk.verify_token(sign(@ec_key, 'ES256', RSA_KID))
    end
  end

  def test_rs256_token_with_ec_key_kid_is_rejected
    sdk, = build_sdk([@rsa_jwk, @ec_jwk])

    assert_raises(JWT::IncorrectAlgorithm) do
      sdk.verify_token(sign(@rsa_key, 'RS256', EC_KID))
    end
  end

  def test_jwks_without_alg_still_bind_algorithm_to_key_type
    sdk, = build_sdk([without_alg(@rsa_jwk), without_alg(@ec_jwk)])

    # Without a declared alg, the key type alone decides.
    assert_equal 'user_test', sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))['sub']
    assert_equal 'user_test', sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))['sub']
    assert_raises(JWT::IncorrectAlgorithm) { sdk.verify_token(sign(@ec_key, 'ES256', RSA_KID)) }
    assert_raises(JWT::IncorrectAlgorithm) { sdk.verify_token(sign(@rsa_key, 'RS256', EC_KID)) }
  end

  def test_token_alg_other_than_jwk_alg_is_rejected
    # GIVEN an RSA key declaring RS256 and a caller that also allows RS512
    sdk, = build_sdk([@rsa_jwk])

    # THEN an RS512 token signed by that same RSA key is still rejected
    assert_raises(JWT::IncorrectAlgorithm) do
      sdk.verify_token(sign(@rsa_key, 'RS512', RSA_KID), algorithms: %w[RS256 RS512])
    end
  end

  def test_es256_token_with_non_p256_ec_key_is_rejected
    p384_jwk = JWT::JWK.new(OpenSSL::PKey::EC.generate('secp384r1'), {kid: EC_KID, use: 'sig'}).export
    sdk, = build_sdk([p384_jwk])
    # The jwt gem refuses to sign ES256 with a P-384 key, so build the token by hand.
    segments = [{alg: 'ES256', kid: EC_KID, cat: ::Clerk::SESSION_TOKEN_CATEGORY}, {sub: 'user_test', exp: Time.now.to_i + 3600}]
               .map { |part| Base64.urlsafe_encode64(JSON.generate(part), padding: false) }
    token = [*segments, Base64.urlsafe_encode64('x' * 64, padding: false)].join('.')

    assert_raises(JWT::IncorrectAlgorithm) { sdk.verify_token(token) }
  end

  def test_none_and_hs256_tokens_are_rejected
    sdk, = build_sdk([@rsa_jwk, @ec_jwk])
    payload = {sub: 'user_test', exp: Time.now.to_i + 3600}

    none_token = JWT.encode(payload, nil, 'none', {kid: RSA_KID})
    hs256_token = JWT.encode(payload, 'secret', 'HS256', {kid: RSA_KID})

    assert_raises(JWT::IncorrectAlgorithm) { sdk.verify_token(none_token) }
    assert_raises(JWT::IncorrectAlgorithm) { sdk.verify_token(hs256_token) }
  end

  def test_algorithm_option_ignores_case_but_token_header_does_not
    sdk, = build_sdk([@rsa_jwk, @ec_jwk])

    assert_equal 'user_test', sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID), algorithms: ['rs256'])['sub']
    assert_equal 'user_test', sdk.verify_token(sign(@ec_key, 'ES256', EC_KID), algorithms: [:es256])['sub']

    # A token whose own alg header is lowercase is still rejected.
    segments = [{alg: 'rs256', kid: RSA_KID, cat: ::Clerk::SESSION_TOKEN_CATEGORY}, {sub: 'user_test', exp: Time.now.to_i + 3600}]
               .map { |part| Base64.urlsafe_encode64(JSON.generate(part), padding: false) }
    signature = @rsa_key.sign('SHA256', segments.join('.'))
    token = [*segments, Base64.urlsafe_encode64(signature, padding: false)].join('.')
    assert_raises(JWT::IncorrectAlgorithm) { sdk.verify_token(token, algorithms: ['rs256']) }
  end

  def test_token_without_kid_raises_the_jwt_gems_missing_kid_error
    sdk, fetches = build_sdk([@rsa_jwk])

    error = assert_raises(JWT::VerificationError) { sdk.verify_token(sign(@rsa_key, 'RS256', nil)) }
    # jwt 3.3+ raises SignatureError for a missing kid; older 3.x has no such class.
    assert_kind_of JWT::SignatureError, error if defined?(JWT::SignatureError)
    assert_empty fetches
  end

  def test_fetch_returns_the_cached_keys
    # GIVEN a JWKS that gains the EC key after the first load
    sdk, fetches = build_sdk([@rsa_jwk], [@rsa_jwk, @ec_jwk])
    cache = ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope)

    # THEN fetch loads the keys once and then serves them from the cache
    assert_equal([RSA_KID], cache.fetch(sdk).map { |key| key['kid'] })
    assert_equal([RSA_KID], cache.fetch(sdk).map { |key| key['kid'] })
    assert_equal 1, fetches.size

    # AND kid_not_found loads them again once the refetch interval has passed
    allow_kid_miss_refetch(sdk)
    assert_equal([RSA_KID, EC_KID], cache.fetch(sdk, kid_not_found: true).map { |key| key['kid'] })
    assert_equal 2, fetches.size
  end

  def test_unknown_kid_refetches_once_then_verifies
    # GIVEN cached keys that do not include the instance's EC key
    sdk, fetches = build_sdk([@rsa_jwk], [@rsa_jwk, @ec_jwk])
    sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))
    assert_equal 1, fetches.size
    allow_kid_miss_refetch(sdk)

    # WHEN an ES256 token arrives, THEN one refetch picks up the new key
    claims = sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))
    assert_equal 'user_test', claims['sub']
    assert_equal 2, fetches.size

    # AND the refetched keys are cached for later tokens
    sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))
    assert_equal 2, fetches.size
  end

  def test_unknown_kid_fails_after_one_refetch_without_listing_kids
    # GIVEN warm cached keys
    sdk, fetches = build_sdk([@rsa_jwk, @ec_jwk])
    sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))
    stray_key = OpenSSL::PKey::EC.generate('prime256v1')
    allow_kid_miss_refetch(sdk)

    # WHEN a token names a kid the JWKS does not hold, THEN it fails after one refetch
    error = assert_raises(JWT::VerificationError) do
      sdk.verify_token(sign(stray_key, 'ES256', 'ins_other:ik_unknown'))
    end
    assert_equal 2, fetches.size
    refute_includes error.message, RSA_KID
    refute_includes error.message, EC_KID
  end

  def test_refetch_stops_trusting_removed_keys
    # GIVEN the RSA key is cached, then dropped from the JWKS
    sdk, = build_sdk([@rsa_jwk], [@ec_jwk])
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)
    allow_kid_miss_refetch(sdk)

    # WHEN an unknown kid triggers a refetch
    sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))

    # THEN the removed RSA key no longer verifies
    assert_raises(JWT::VerificationError) { sdk.verify_token(rsa_token) }
  end

  def test_failed_refetch_for_unknown_kid_keeps_cached_keys
    # GIVEN cached keys, and a JWKS endpoint that then starts failing
    sdk, fetches = build_sdk([@rsa_jwk], :error)
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)
    allow_kid_miss_refetch(sdk)

    # WHEN a token with an unknown kid triggers a failed refetch
    assert_raises(JWT::VerificationError) do
      sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))
    end
    assert_equal 2, fetches.size

    # THEN keys that were already cached still verify
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']

    # AND another unknown kid does not refetch while the cooldown lasts
    assert_raises(JWT::VerificationError) do
      sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))
    end
    assert_equal 2, fetches.size
  end

  def test_failed_forced_refresh_does_not_fall_back_to_cached_keys
    # GIVEN cached keys, and a JWKS endpoint that then starts failing
    sdk, fetches = build_sdk([@rsa_jwk], :error)
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)

    # WHEN a forced refresh fails, THEN the token fails rather than
    # verifying with a key the JWKS may no longer hold
    assert_raises(JWT::VerificationError) { sdk.verify_token(rsa_token, force_refresh_jwks: true) }
    assert_nil ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope).fetch(sdk, force_refresh: true)
    assert_equal 3, fetches.size

    # AND ordinary verification still uses the cached key
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']
  end

  def test_concurrent_unknown_kid_misses_share_one_refetch
    # GIVEN cached keys that lack EC_KID
    release = Queue.new
    sdk, fetches = build_sdk([@rsa_jwk], [@rsa_jwk, @ec_jwk], on_fetch: ->(count) { release.pop if count == 2 })
    cache = ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope)
    assert cache.find(sdk, RSA_KID)
    allow_kid_miss_refetch(sdk)

    # WHEN several requests miss EC_KID while the first refetch is held open
    threads = Array.new(5) { Thread.new { cache.find(sdk, EC_KID) } }
    Thread.pass until fetches.size == 2
    sleep 0.2 # let the other threads queue behind the held refetch
    release << true

    # THEN one refetch serves all of them
    threads.each { |thread| assert_equal EC_KID, thread.value['kid'] }
    assert_equal 2, fetches.size
    assert_equal 'user_test', sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))['sub']
    assert_equal 2, fetches.size
  end

  def test_cached_kid_verifies_while_unknown_kid_refetch_is_in_flight
    # GIVEN cached RSA keys, and a request whose unknown-kid refetch is held open
    release = Queue.new
    sdk, fetches = build_sdk([@rsa_jwk], [@rsa_jwk, @ec_jwk], on_fetch: ->(count) { release.pop if count == 2 })
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)
    allow_kid_miss_refetch(sdk)
    refetching = Thread.new { sdk.verify_token(sign(@ec_key, 'ES256', EC_KID)) }
    Thread.pass until fetches.size == 2

    # WHEN a token with a cached kid arrives meanwhile
    cached = Thread.new { sdk.verify_token(rsa_token) }

    # THEN it verifies without waiting for the refetch
    assert cached.join(2), 'cached-kid verification blocked behind the refetch'
    assert_equal 'user_test', cached.value['sub']
  ensure
    release << true
    assert_equal 'user_test', refetching.value['sub'] if refetching
  end

  def test_expired_cache_keeps_keys_when_reload_times_out
    # GIVEN cached keys past their lifetime, and a JWKS endpoint that times out
    sdk, fetches = build_sdk([@rsa_jwk], :timeout)
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)
    cache = ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope)
    cache.instance_variable_set(:@last_update, Time.now.to_i - ::Clerk::SDK::JWKS_CACHE_LIFETIME - 1)

    # WHEN the expiry reload fails, THEN the cached key still verifies
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']
    assert_operator fetches.size, :>, 1

    # AND later requests use the cached key without waiting on another reload
    attempts = fetches.size
    sdk.verify_token(rsa_token)
    assert_equal attempts, fetches.size

    # AND the reload is tried again once the cooldown has passed
    cache.instance_variable_set(:@last_failure, Time.now.to_i - ::Clerk::JWKSCache::LOAD_RETRY_COOLDOWN - 1)
    sdk.verify_token(rsa_token)
    assert_operator fetches.size, :>, attempts
  end

  def test_cold_cache_with_failing_jwks_loads_once_per_request
    sdk, fetches = build_sdk(:error)

    assert_raises(JWT::VerificationError) { sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID)) }
    assert_equal 1, fetches.size
  end

  def test_jwks_timeout_fails_verification_and_keeps_cached_keys
    # GIVEN cached keys, and a JWKS endpoint that then times out
    sdk, fetches = build_sdk([@rsa_jwk], :timeout)
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)
    allow_kid_miss_refetch(sdk)

    # WHEN an unknown kid triggers a refetch that times out, THEN the token
    # fails verification instead of raising a transport error, within the
    # bounded retry budget
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_raises(JWT::VerificationError) do
      sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))
    end
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 6
    assert_operator fetches.size, :>, 1

    # AND keys that were already cached still verify
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']
  end

  def test_jwks_load_uses_the_sdk_timeout
    # GIVEN an SDK without a timeout, as the Rack middleware builds it, THEN
    # the JWKS load sets none, so a slow response is waited for, not failed
    sdk, _, timeouts = build_sdk([@rsa_jwk])
    sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))
    assert_equal [nil], timeouts

    # GIVEN an SDK with a timeout, THEN the JWKS load uses it
    sdk, _, timeouts = build_sdk([@rsa_jwk], timeout_ms: 10_000)
    sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))
    assert_equal [10.0], timeouts
  end

  def test_unknown_kid_refetches_at_most_once_per_interval
    # GIVEN keys that were just loaded
    sdk, fetches = build_sdk([@rsa_jwk])
    sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))
    stray_key = OpenSSL::PKey::EC.generate('prime256v1')

    # WHEN tokens with made-up kids arrive right after that load
    3.times do |i|
      assert_raises(JWT::VerificationError) { sdk.verify_token(sign(stray_key, 'ES256', "ins_other:ik_#{i}")) }
    end

    # THEN none of them reaches the Backend API
    assert_equal 1, fetches.size

    # AND once the interval has passed, the next miss refetches
    allow_kid_miss_refetch(sdk)
    assert_raises(JWT::VerificationError) { sdk.verify_token(sign(stray_key, 'ES256', 'ins_other:ik_late')) }
    assert_equal 2, fetches.size
  end

  def test_interrupted_reload_still_counts_as_a_failed_load
    # GIVEN cached keys past their lifetime, and a reload that a request
    # timeout interrupts before the load can record its outcome
    sdk, = build_sdk([@rsa_jwk])
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)
    cache = ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope)
    cache.instance_variable_set(:@last_update, Time.now.to_i - ::Clerk::SDK::JWKS_CACHE_LIFETIME - 1)
    loads = 0
    cache.define_singleton_method(:load_keys) do |_sdk|
      loads += 1
      raise RequestTimeout
    end

    # WHEN the reload is interrupted, THEN the interrupt reaches the caller
    assert_raises(RequestTimeout) { sdk.verify_token(rsa_token) }

    # AND later requests use the cached key instead of starting another load
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']
    assert_equal 1, loads
  end

  def test_request_timeout_during_jwks_call_keeps_cached_keys
    # GIVEN cached keys past their lifetime, and a JWKS call that a request
    # timeout interrupts (the generated client re-raises it as a RuntimeError)
    sdk, fetches = build_sdk([@rsa_jwk], :interrupt)
    rsa_token = sign(@rsa_key, 'RS256', RSA_KID)
    sdk.verify_token(rsa_token)
    cache = ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope)
    cache.instance_variable_set(:@last_update, Time.now.to_i - ::Clerk::SDK::JWKS_CACHE_LIFETIME - 1)

    # WHEN the reload is interrupted, THEN the token verifies with the cached key
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']

    # AND the next request does not call the JWKS endpoint again
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']
    assert_equal 2, fetches.size
  end

  def test_malformed_jwks_fails_verification_with_a_jwt_error
    sdk, = build_sdk(:malformed)

    assert_raises(JWT::VerificationError) { sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID)) }
  end

  private

  # Builds an SDK whose JWKS endpoint serves each of `responses` in turn
  # (repeating the last one): an array of JWKs, :error for a failed fetch,
  # :timeout for a request that times out, :interrupt for a request that a
  # request timeout interrupts, or :malformed for a 200 with an unusable body.
  # `on_fetch` is called with the fetch
  # count before each response is returned. `sdk_options` are passed to
  # Clerk::SDK.new. Returns the SDK, the responses served, and the request
  # timeout of each fetch.
  def build_sdk(*responses, on_fetch: nil, **sdk_options)
    fetches = []
    timeouts = []
    stubs = Faraday::Adapter::Test::Stubs.new
    stubs.get('/v1/jwks') do |env|
      response = responses[[fetches.size, responses.size - 1].min]
      fetches << response
      timeouts << env.request.timeout
      on_fetch&.call(fetches.size)
      case response
      when :timeout then raise Faraday::TimeoutError
      when :interrupt then raise RequestTimeout
      when :malformed then [200, {'Content-Type' => 'application/json'}, '{"keys":[null]}']
      when :error then [429, {'Content-Type' => 'application/json'}, JSON.generate(errors: [])]
      else [200, {'Content-Type' => 'application/json'}, JSON.generate(keys: response)]
      end
    end

    sdk = ::Clerk::SDK.new(
      # A unique secret key gives each test its own JWKS cache.
      secret_key: "sk_test_#{SecureRandom.hex(8)}",
      client: Faraday.new { |builder| builder.adapter :test, stubs },
      server_url: 'https://api.clerk.com/v1',
      **sdk_options
    )
    [sdk, fetches, timeouts]
  end

  # Makes the next unknown kid refetch, as if KID_MISS_REFETCH_INTERVAL had
  # passed since the last load.
  def allow_kid_miss_refetch(sdk)
    ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope)
                .instance_variable_set(:@last_attempt, Time.now.to_i - ::Clerk::JWKSCache::KID_MISS_REFETCH_INTERVAL)
  end

  def without_alg(jwk)
    jwk.reject { |name, _| name == :alg }
  end

  def sign(key, alg, kid)
    JWT.encode({sub: 'user_test', exp: Time.now.to_i + 3600}, key, alg, {kid: kid, cat: ::Clerk::SESSION_TOKEN_CATEGORY})
  end
end
