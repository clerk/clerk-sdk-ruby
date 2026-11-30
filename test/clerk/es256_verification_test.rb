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

  def setup
    @rsa_key = OpenSSL::PKey::RSA.generate(2048)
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
    segments = [{alg: 'ES256', kid: EC_KID}, {sub: 'user_test', exp: Time.now.to_i + 3600}]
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

  def test_unknown_kid_refetches_once_then_verifies
    # GIVEN cached keys that do not include the instance's EC key
    sdk, fetches = build_sdk([@rsa_jwk], [@rsa_jwk, @ec_jwk])
    sdk.verify_token(sign(@rsa_key, 'RS256', RSA_KID))
    assert_equal 1, fetches.size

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

    # WHEN a token with an unknown kid triggers a failed refetch
    assert_raises(JWT::VerificationError) do
      sdk.verify_token(sign(@ec_key, 'ES256', EC_KID))
    end
    assert_equal 2, fetches.size

    # THEN keys that were already cached still verify
    assert_equal 'user_test', sdk.verify_token(rsa_token)['sub']
  end

  def test_concurrent_unknown_kid_misses_share_one_refetch
    # GIVEN several requests that read the cached keys and missed EC_KID
    release = Queue.new
    sdk, fetches = build_sdk([@rsa_jwk], [@rsa_jwk, @ec_jwk], on_fetch: ->(count) { release.pop if count == 2 })
    cache = ::Clerk::SDK.jwks_cache(sdk.jwks_cache_scope)
    keys, generation = cache.fetch_with_generation(sdk)
    refute(keys.any? { |key| key['kid'] == EC_KID })

    # WHEN they all refetch while the first refetch is held open
    threads = Array.new(5) do
      Thread.new { cache.fetch_with_generation(sdk, kid_not_found: true, seen_generation: generation).first }
    end
    Thread.pass until fetches.size == 2
    sleep 0.2 # let the other threads queue behind the held refetch
    release << true

    # THEN one refetch serves all of them
    threads.each { |thread| assert(thread.value.any? { |key| key['kid'] == EC_KID }) }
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

    # AND the next request tries the reload again
    attempts = fetches.size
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

  private

  # Builds an SDK whose JWKS endpoint serves each of `responses` in turn
  # (repeating the last one): an array of JWKs, :error for a failed fetch, or
  # :timeout for a request that times out. `on_fetch` is called with the fetch
  # count before each response is returned.
  def build_sdk(*responses, on_fetch: nil)
    fetches = []
    stubs = Faraday::Adapter::Test::Stubs.new
    stubs.get('/v1/jwks') do
      response = responses[[fetches.size, responses.size - 1].min]
      fetches << response
      on_fetch&.call(fetches.size)
      case response
      when :timeout then raise Faraday::TimeoutError
      when :error then [429, {'Content-Type' => 'application/json'}, JSON.generate(errors: [])]
      else [200, {'Content-Type' => 'application/json'}, JSON.generate(keys: response)]
      end
    end

    sdk = ::Clerk::SDK.new(
      # A unique secret key gives each test its own JWKS cache.
      secret_key: "sk_test_#{SecureRandom.hex(8)}",
      client: Faraday.new { |builder| builder.adapter :test, stubs },
      server_url: 'https://api.clerk.com/v1'
    )
    [sdk, fetches]
  end

  def without_alg(jwk)
    jwk.reject { |name, _| name == :alg }
  end

  def sign(key, alg, kid)
    JWT.encode({sub: 'user_test', exp: Time.now.to_i + 3600}, key, alg, {kid: kid})
  end
end
