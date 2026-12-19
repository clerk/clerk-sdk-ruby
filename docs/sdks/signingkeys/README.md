# SigningKeys

## Overview

### Available Operations

* [list](#list) - List signing keys
* [promote](#promote) - Promote a signing key
* [rollback](#rollback) - Roll back to a signing key
* [revoke](#revoke) - Revoke a signing key

## list

Returns a paginated list of the instance's active (`signing` and `verify_only`) signing keys, ordered newest first.
Revoked keys are excluded. Private key material is never returned.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="ListSigningKeys" method="get" path="/signing_keys" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.signing_keys.list(limit: 10, offset: 0)

unless res.signing_keys.nil?
  # handle response
end

```

### Parameters

| Parameter                                                                                                                                 | Type                                                                                                                                      | Required                                                                                                                                  | Description                                                                                                                               |
| ----------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------- |
| `limit`                                                                                                                                   | *Crystalline::Nilable.new(::Integer)*                                                                                                     | :heavy_minus_sign:                                                                                                                        | Applies a limit to the number of results returned.<br/>Can be used for paginating the results together with `offset`.                     |
| `offset`                                                                                                                                  | *Crystalline::Nilable.new(::Integer)*                                                                                                     | :heavy_minus_sign:                                                                                                                        | Skip the first `offset` results when paginating.<br/>Needs to be an integer greater or equal to zero.<br/>To be used in conjunction with `limit`. |

### Response

**[Crystalline::Nilable.new(Models::Operations::ListSigningKeysResponse)](../../models/operations/listsigningkeysresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 400, 401, 403, 422          | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## promote

Promotes a `verify_only` signing key to `signing` so that it signs new tokens, demoting the previously active signing key to `verify_only`.
The demoted key continues to verify existing tokens until it is revoked.

Only promote a new key after all of your token verifiers and JWKS caches have fetched it; otherwise tokens signed by the promoted key may be rejected until caches refresh. The API does not enforce a wait because only you know when your verifiers have the new key.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="PromoteSigningKey" method="post" path="/signing_keys/{signing_key_id}/promote" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.signing_keys.promote(signing_key_id: '<id>')

unless res.signing_key.nil?
  # handle response
end

```

### Parameters

| Parameter                             | Type                                  | Required                              | Description                           |
| ------------------------------------- | ------------------------------------- | ------------------------------------- | ------------------------------------- |
| `signing_key_id`                      | *::String*                            | :heavy_check_mark:                    | The ID of the signing key to promote. |

### Response

**[Crystalline::Nilable.new(Models::Operations::PromoteSigningKeyResponse)](../../models/operations/promotesigningkeyresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 401, 403, 404, 409, 422     | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## rollback

Promotes a `verify_only` signing key back to `signing` as a rollback of a previous promotion, demoting the currently active signing key to `verify_only` without scheduling automatic revocation of the demoted key.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="RollbackSigningKey" method="post" path="/signing_keys/{signing_key_id}/rollback" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.signing_keys.rollback(signing_key_id: '<id>')

unless res.signing_key.nil?
  # handle response
end

```

### Parameters

| Parameter                                  | Type                                       | Required                                   | Description                                |
| ------------------------------------------ | ------------------------------------------ | ------------------------------------------ | ------------------------------------------ |
| `signing_key_id`                           | *::String*                                 | :heavy_check_mark:                         | The ID of the signing key to roll back to. |

### Response

**[Crystalline::Nilable.new(Models::Operations::RollbackSigningKeyResponse)](../../models/operations/rollbacksigningkeyresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 401, 403, 404, 409, 422     | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## revoke

Revokes a `verify_only` signing key so that it is no longer trusted for token verification or published in JWKS.
The currently active `signing` key cannot be revoked; promote another key first.

Only revoke a demoted key after all tokens signed with it have expired and no verifiers still rely on it. The API does not enforce a wait because only you know when your verifiers no longer need the old key.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="RevokeSigningKey" method="post" path="/signing_keys/{signing_key_id}/revoke" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.signing_keys.revoke(signing_key_id: '<id>')

unless res.signing_key.nil?
  # handle response
end

```

### Parameters

| Parameter                            | Type                                 | Required                             | Description                          |
| ------------------------------------ | ------------------------------------ | ------------------------------------ | ------------------------------------ |
| `signing_key_id`                     | *::String*                           | :heavy_check_mark:                   | The ID of the signing key to revoke. |

### Response

**[Crystalline::Nilable.new(Models::Operations::RevokeSigningKeyResponse)](../../models/operations/revokesigningkeyresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 401, 403, 404, 409, 422     | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |