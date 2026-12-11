# frozen_string_literal: true

require 'clerk/constants'
require 'clerk/jwks_cache'
require 'clerk/openapiclient'
# require 'clerk/version'
require 'digest'
require 'jwt'

module Clerk
  class SDK < Clerk::OpenAPIClient
    # DEFAULT_HEADERS = {
    #   "User-Agent": "Clerk/#{Clerk::VERSION}; Faraday/#{Faraday::VERSION}; Ruby/#{RUBY_VERSION}",
    #   "X-Clerk-SDK": "ruby/#{Clerk::VERSION}",
    #   "Clerk-API-Version": "2025-04-10",
    # }

    # How often (in seconds) should JWKs be refreshed
    JWKS_CACHE_LIFETIME = 3600 # 1 hour

    # Signature algorithms #verify_token can accept. Clerk signs session tokens
    # with the instance's RSA key (RS256) or its EC P-256 key (ES256).
    SUPPORTED_ALGORITHMS = %w[RS256 RS384 RS512 ES256].freeze
    DEFAULT_ALGORITHMS = %w[RS256 ES256].freeze

    DEFAULT_TOKEN_CATEGORIES = [SESSION_TOKEN_CATEGORY, JWT_TEMPLATE_CATEGORY].freeze
    DEFAULT_REQUIRED_CLAIMS = %w[sub exp].freeze

    # One JWKS cache per Clerk instance. A single process-wide cache would let a
    # token minted by one instance verify against another, since the keys it
    # holds are whichever instance refreshed last and no issuer check runs.
    # The cache still outlives individual SDK objects, because
    # `authenticate_request` builds a fresh SDK per request.
    # rubocop:disable Style/ClassVars
    @@jwks_caches = {}
    @@jwks_caches_mutex = Mutex.new
    # rubocop:enable Style/ClassVars

    # Returns the JWKS cache for a single Clerk instance. `scope` must identify
    # that instance; see #jwks_cache_scope.
    def self.jwks_cache(scope)
      @@jwks_caches_mutex.synchronize do
        @@jwks_caches[scope] ||= JWKSCache.new(JWKS_CACHE_LIFETIME)
      end
    end

    # Opaque identifier for the Clerk instance this SDK talks to. The secret key
    # is hashed so it is never retained as a cache key.
    attr_reader :jwks_cache_scope

    def initialize(client: nil, retry_config: nil, timeout_ms: nil, secret_key: nil, security_source: nil, server_idx: nil, server_url: nil, url_params: nil)
      secret_key ||= Clerk.configuration.secret_key
      @jwks_cache_scope = Digest::SHA256.hexdigest(
        [server_url, server_idx, secret_key].join("\0")
      )
      super(
        client: client,
        retry_config: retry_config,
        timeout_ms: timeout_ms,
        bearer_auth: secret_key,
        security_source: security_source,
        server_idx: server_idx,
        server_url: server_url,
        url_params: url_params
      )
    end

    # Returns the decoded JWT payload without verifying if the signature is valid.
    #
    # WARNING: This will not verify whether the signature is valid. You should not
    # use this for untrusted messages! You most likely want to use `verify_token`.
    def decode_token(token)
      JWT.decode(token, nil, false).first
    end

    # Decode the JWT and verify it's valid (verify claims, signature etc.) using the provided algorithms.
    #
    # The token is verified with the instance's JWKS key whose kid matches the
    # token's kid header. The key decides which algorithm the signature may use:
    # an RSA key verifies RS256 (and RS384/RS512 when passed in `algorithms`)
    # and an EC P-256 key verifies ES256, so a token never chooses an
    # algorithm its key was not made for. `algorithms` can only narrow
    # SUPPORTED_ALGORITHMS.
    #
    # JWKS are cached for JWKS_CACHE_LIFETIME seconds, in order to avoid unecessary roundtrips.
    # A token whose kid is not cached refetches the JWKS once before failing,
    # at most once every JWKSCache::KID_MISS_REFETCH_INTERVAL seconds.
    # JWKS loads use the SDK's `timeout_ms` and retry for at most
    # JWKSCache::FETCH_MAX_ELAPSED_MS. If a load fails, the cached keys keep
    # being used and no reload is tried for JWKSCache::LOAD_RETRY_COOLDOWN seconds.
    # In order to invalidate the cache, pass `force_refresh_jwks: true`; if that
    # reload fails, the token fails verification.
    #
    # `timeout` is the leeway, in seconds, allowed when checking the token's exp claim.
    #
    # `token_categories` lists the accepted values of the token's `cat` header.
    #
    # `required_claims` lists claim names, as strings, that must be present; their values aren't checked.
    def verify_token(token, force_refresh_jwks: false, algorithms: DEFAULT_ALGORITHMS, timeout: 5,
                     token_categories: DEFAULT_TOKEN_CATEGORIES, required_claims: DEFAULT_REQUIRED_CLAIMS)
      # The jwt gem matches algorithm names ignoring case, so callers may pass 'rs256'.
      algorithms = Array(algorithms).map { |alg| alg.to_s.upcase } & SUPPORTED_ALGORITHMS

      begin
        claims = JWT.decode(token, nil, true, algorithms: algorithms, exp_leeway: timeout,
                                              required_claims: required_claims) do |header|
          raise JWT::DecodeError, 'Invalid token category' unless Array(token_categories).include?(header['cat'])

          verification_key(header, force_refresh: force_refresh_jwks)
        end.first
      rescue JWT::ExpiredSignature => e
        raise e
      rescue JWT::InvalidIatError => e
        raise e
      rescue JWT::DecodeError => e
        raise e
      rescue StandardError => e
        raise e
      end

      # orgs
      if claims['v'].nil? || claims['v'] == 1
        claims['v'] = 1
      elsif claims['v'] == 2 && claims['o']
        claims['org_id']          = claims['o'].fetch('id', nil)
        claims['org_slug']        = claims['o'].fetch('slg', nil)
        claims['org_role']        = "org:#{claims['o'].fetch('rol', nil)}"

        org_permissions = compute_org_permissions_from_v2_token(claims)
        claims['org_permissions'] = org_permissions if org_permissions.any?
        claims.delete('o')
        claims.delete('fea')
      end

      claims
    end

    private

    # Returns the public key for the JWKS entry whose kid matches the token's
    # kid header, refetching the JWKS once if no cached key matches. The kid is
    # compared as an opaque string: ES256 kids are composite
    # (`ins_<instance id>:<key id>`).
    def verification_key(header, force_refresh: false)
      kid = header['kid']
      # The jwt gem's own JWKS lookup raises SignatureError for a missing kid
      # (DecodeError before jwt 3.3), and callers may rescue that.
      # VerificationError is a subclass of it in every jwt 3.x.
      raise JWT::VerificationError, 'Token is missing the kid header' unless kid.is_a?(String) && !kid.empty?

      jwk = SDK.jwks_cache(@jwks_cache_scope).find(self, kid, force_refresh: force_refresh)
      raise JWT::VerificationError, "Could not find public key for kid #{kid}" unless jwk

      unless key_compatible_with_algorithm?(jwk, header['alg'])
        raise JWT::IncorrectAlgorithm, "Token algorithm #{header['alg']} cannot be verified with the key for kid #{kid}"
      end

      JWT::JWK.new(jwk.transform_keys(&:to_sym)).verify_key
    end

    # Mirrors isKeyCompatibleWithAlgorithm in @clerk/backend: the key type must
    # match the algorithm family, ES256 needs a P-256 key, and a key that
    # declares an alg only verifies that alg.
    def key_compatible_with_algorithm?(jwk, alg)
      return false if jwk['alg'] && jwk['alg'] != alg

      case alg
      when 'RS256', 'RS384', 'RS512' then jwk['kty'] == 'RSA'
      when 'ES256' then jwk['kty'] == 'EC' && jwk['crv'] == 'P-256'
      else false
      end
    end

    # Decodes the `fea`/`o.per`/`o.fpm` triple of a v2 session token into
    # `org:<feature>:<action>` permission strings. Anything that cannot be
    # decoded with confidence is skipped rather than guessed at, so malformed
    # claims can only ever narrow the permission set, never widen it.
    def compute_org_permissions_from_v2_token(claims)
      features    = claims['fea'] ? claims['fea'].split(',') : []
      permissions = claims['o']['per'] ? claims['o']['per'].split(',') : []
      mappings    = claims['o']['fpm'] ? claims['o']['fpm'].split(',') : []
      org_permissions = []

      mappings.each_with_index do |mapping, i|
        # Each mapping is positionally aligned to a feature. A mapping without a
        # matching feature entry cannot be attributed to anything, so skip it.
        next if features[i].nil?

        scope, feature = features[i].split(':')

        next if scope.nil? || feature.nil? # malformed feature entry
        next if !scope.include?('o') # not an orgs-related permission
        # Only a non-negative decimal integer is a valid mask. The backend builds
        # these masks in a signed 64-bit integer, so an action at index 63
        # overflows into a negative value whose binary representation is a minus
        # sign followed by ones ("-111...1"); walking that string character by
        # character would grant every one of those bits. Reject anything that is
        # not a plain non-negative decimal, mirroring `decimalToBinaryBits` in
        # @clerk/shared, which fails closed the same way.
        next if !/\A\d+\z/.match?(mapping)

        mapping.to_i.to_s(2).reverse.each_char.each_with_index do |bit, j|
          next if bit != '1'
          next if permissions[j].nil? # mask has more bits than the permission vocabulary

          org_permissions << "org:#{feature}:#{permissions[j]}"
        end
      end

      org_permissions
    end
  end
end
