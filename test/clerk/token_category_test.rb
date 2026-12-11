# frozen_string_literal: true

require 'faraday'
require 'faraday/adapter/test'
require 'json'
require 'jwt'
require 'minitest/autorun'
require 'openssl'
require 'rack'
require 'rack/mock'
require 'securerandom'
require_relative '../../lib/clerk/rack_middleware'

class TokenCategoryTest < Minitest::Test
  KID = 'ins_test'
  TEMPLATE = ::Clerk::JWT_TEMPLATE_CATEGORY
  SESSION = ::Clerk::SESSION_TOKEN_CATEGORY
  M2M = 'cl_B7d4PD333AAA'
  ID_TOKEN = 'cl_B7d4PD444AAA'
  DEV_SECRET_KEY = 'sk_test_development'
  Config = Struct.new(:secret_key, :publishable_key)

  def setup
    @key = OpenSSL::PKey::RSA.generate(2048)
    @fetches = []
    jwk = JWT::JWK.new(@key, {kid: KID, alg: 'RS256', use: 'sig'}).export
    stubs = Faraday::Adapter::Test::Stubs.new
    stubs.get('/v1/jwks') do
      @fetches << :jwks
      [200, {'Content-Type' => 'application/json'}, JSON.generate(keys: [jwk])]
    end
    @secret_key = "sk_live_#{SecureRandom.hex(8)}"
    @sdk = ::Clerk::SDK.new(
      secret_key: @secret_key,
      client: Faraday.new { |builder| builder.adapter :test, stubs },
      server_url: 'https://api.clerk.com/v1'
    )
  end

  def test_verify_token_accepts_session_and_template_categories
    assert_equal 'user_test', @sdk.verify_token(sign(cat: SESSION))['sub']
    assert_equal 'user_test', @sdk.verify_token(sign(cat: TEMPLATE))['sub']
  end

  def test_verify_token_rejects_other_categories_before_resolving_keys
    [nil, M2M, ID_TOKEN, 'unknown'].each do |cat|
      assert_raises(JWT::DecodeError) { @sdk.verify_token(sign(cat: cat)) }
    end
    assert_empty @fetches
  end

  def test_verify_token_accepts_custom_categories
    assert_equal 'user_test', @sdk.verify_token(sign(cat: nil), token_categories: [nil])['sub']
    assert_raises(JWT::DecodeError) { @sdk.verify_token(sign(cat: TEMPLATE), token_categories: [SESSION]) }
  end

  def test_verify_token_requires_sub_and_exp
    [{sub: nil}, {exp: nil}].each do |missing|
      token = encode({sub: 'user_test', exp: Time.now.to_i + 3600}.merge(missing).compact, cat: SESSION)
      assert_raises(JWT::MissingRequiredClaim) { @sdk.verify_token(token) }
    end
  end

  def test_verify_token_rejects_handshake_token
    assert_raises(JWT::MissingRequiredClaim) { @sdk.verify_token(handshake_token(cat: SESSION, session_token: sign(cat: SESSION))) }
  end

  def test_header_token_requires_session_category
    assert_signed_in(resolve(header_env(sign(cat: SESSION))))

    [nil, TEMPLATE, M2M, ID_TOKEN].each do |cat|
      env = header_env(sign(cat: cat))
      assert_token_type_mismatch(resolve(env))
    end
  end

  def test_cookie_token_requires_session_category
    assert_signed_in(resolve(cookie_env(sign(cat: SESSION))))

    [nil, TEMPLATE, M2M, ID_TOKEN].each do |cat|
      env = cookie_env(sign(cat: cat))
      assert_token_type_mismatch(resolve(env))
    end
  end

  def test_malformed_header_token_is_token_invalid
    env = header_env('not.a.jwt')
    status, headers, _body, env = resolve(env)

    assert_nil status
    assert_equal ::Clerk::TokenVerificationErrorReason::TOKEN_INVALID, headers[::Clerk::AUTH_REASON_HEADER]
    assert_nil env['clerk']
  end

  def test_non_object_header_is_rejected_without_raising
    %w[bnVsbA.e30.eA dHJ1ZQ.e30.eA].each do |token|
      status, _headers, _body, env = resolve(cookie_env(token))
      assert_nil status
      assert_nil env['clerk']

      status, _headers, _body, env = resolve(handshake_env(token))
      assert_equal 401, status
      assert_nil env['clerk']
    end
  end

  def test_invalid_utf8_cookie_token_is_rejected_without_raising
    status, _headers, _body, env = resolve(cookie_env("\xFF\xFE.e30.eA".b))
    assert_nil status
    assert_nil env['clerk']
  end

  def test_request_rejects_handshake_token_as_session_token
    token = handshake_token(cat: SESSION, session_token: sign(cat: SESSION))

    env = header_env(token)
    status, = resolve(env)
    assert_equal 401, status
    assert_nil env['clerk']

    env = cookie_env(token)
    status, = resolve(env)
    assert_nil status
    assert_nil env['clerk']
  end

  def test_handshake_token_may_omit_category
    [nil, SESSION].each do |cat|
      env = handshake_env(handshake_token(cat: cat, session_token: sign(cat: SESSION)))

      assert_signed_in(resolve(env))
    end
  end

  def test_handshake_token_rejects_other_categories
    env = handshake_env(handshake_token(cat: TEMPLATE, session_token: sign(cat: SESSION)))
    status, headers, = resolve(env)

    assert_equal 401, status
    assert_equal ::Clerk::TokenVerificationErrorReason::TOKEN_INVALID, headers[::Clerk::AUTH_REASON_HEADER]
    assert_nil env['clerk']
  end

  def test_handshake_session_token_requires_session_category
    [nil, TEMPLATE].each do |cat|
      env = handshake_env(handshake_token(cat: SESSION, session_token: sign(cat: cat)))
      status, headers, = resolve(env)

      assert_nil status
      assert_equal ::Clerk::TokenVerificationErrorReason::TOKEN_INVALID, headers[::Clerk::AUTH_REASON_HEADER]
      refute headers.key?(::Clerk::SET_COOKIE_HEADER)
      assert_nil env['clerk']
    end
  end

  def test_development_leeway_retry_requires_session_category
    calls = record_verify_token_calls
    expired = {iat: Time.now.to_i - 7200, exp: Time.now.to_i - 3600}

    env = handshake_env(handshake_token(cat: SESSION, session_token: sign(cat: SESSION, **expired)))

    assert_signed_in(resolve(env, secret_key: DEV_SECRET_KEY))
    assert_includes calls, {token_categories: [SESSION], timeout: 86_400}

    calls.clear
    env = handshake_env(handshake_token(cat: SESSION, session_token: sign(cat: TEMPLATE, **expired)))
    resolve(env, secret_key: DEV_SECRET_KEY)

    assert_nil env['clerk']
    assert_equal([[SESSION, nil], [SESSION]], calls.map { |opts| opts[:token_categories] })
  end

  private

  def sign(cat:, **claims)
    encode({sub: 'user_test', iat: Time.now.to_i, exp: Time.now.to_i + 3600}.merge(claims), cat: cat)
  end

  def encode(payload, cat:)
    header = {kid: KID}
    header[:cat] = cat if cat
    JWT.encode(payload, @key, 'RS256', header)
  end

  def handshake_token(cat:, session_token:)
    encode({handshake: ["__session=#{session_token}; Path=/"]}, cat: cat)
  end

  def header_env(token)
    ::Rack::MockRequest.env_for('https://example.com/', 'HTTP_AUTHORIZATION' => "Bearer #{token}")
  end

  def cookie_env(token)
    cookies = "__session=#{token}; __client_uat=#{Time.now.to_i - 60}"
    ::Rack::MockRequest.env_for('https://example.com/', 'HTTP_COOKIE' => cookies)
  end

  def handshake_env(token)
    ::Rack::MockRequest.env_for('https://example.com/', 'HTTP_COOKIE' => "__clerk_handshake=#{token}")
  end

  def record_verify_token_calls
    calls = []
    original = @sdk.method(:verify_token)
    @sdk.define_singleton_method(:verify_token) do |token, **opts|
      calls << opts
      original.call(token, **opts)
    end
    calls
  end

  def resolve(env, secret_key: @secret_key)
    publishable_key = secret_key.start_with?('sk_test_') ? 'pk_test_Y2xlcmsuZXhhbXBsZS5jb20k' : 'pk_live_Y2xlcmsuZXhhbXBsZS5jb20k'
    config = Config.new(secret_key, publishable_key)
    context = ::Clerk::AuthenticateContext.new(::Rack::Request.new(env), config)
    request = ::Clerk::AuthenticateRequest.new(context)
    sdk = @sdk
    request.define_singleton_method(:sdk) { sdk }
    result = request.resolve(env)
    assert_kind_of Array, result
    [*result, env]
  end

  def assert_token_type_mismatch(result)
    status, headers, _body, env = result

    assert_nil status
    assert_equal ::Clerk::AuthErrorReason::TOKEN_TYPE_MISMATCH, headers[::Clerk::AUTH_REASON_HEADER]
    assert_equal ::Clerk::AuthenticateRequest::TOKEN_TYPE_MISMATCH_MESSAGE, headers[::Clerk::AUTH_MESSAGE_HEADER]
    assert_nil env['clerk']
  end

  def assert_signed_in(result)
    status, _headers, _body, env = result

    assert_nil status
    assert_equal 'user_test', env['clerk'].user_id
  end
end
