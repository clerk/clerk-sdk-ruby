# OauthApplications

## Overview

### Available Operations

* [list](#list) - Get a list of OAuth applications for an instance
* [create](#create) - Create an OAuth application
* [get](#get) - Retrieve an OAuth application by ID
* [update](#update) - Update an OAuth application
* [delete](#delete) - Delete an OAuth application
* [upload_logo](#upload_logo) - Upload a logo for the OAuth application
* [rotate_secret](#rotate_secret) - Rotate the client secret of the given OAuth application
* [revoke_token](#revoke_token) - Revoke an OAuth application token

## list

This request returns the list of OAuth applications for an instance.
Results can be paginated using the optional `limit` and `offset` query parameters.
The OAuth applications are ordered by descending creation date.
Most recent OAuth applications will be returned first.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="ListOAuthApplications" method="get" path="/oauth_applications" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)

req = Models::Operations::ListOAuthApplicationsRequest.new
res = s.oauth_applications.list(request: req)

unless res.o_auth_applications.nil?
  # handle response
end

```

### Parameters

| Parameter                                                                                                   | Type                                                                                                        | Required                                                                                                    | Description                                                                                                 |
| ----------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `request`                                                                                                   | [Models::Operations::ListOAuthApplicationsRequest](../../models/operations/listoauthapplicationsrequest.md) | :heavy_check_mark:                                                                                          | The request object to use for the request.                                                                  |

### Response

**[Crystalline::Nilable.new(Models::Operations::ListOAuthApplicationsResponse)](../../models/operations/listoauthapplicationsresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 400, 403, 422               | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## create

Creates a new OAuth application with the given name and callback URL for an instance.
The callback URL must be a valid URL.
All URL schemes are allowed such as `http://`, `https://`, `myapp://`, etc...

To pre-register a client identified by a Client ID Metadata Document (CIMD), set
`client_id_metadata_document_url` instead. This requires the new OAuth provider. Only `name` and `scopes` may
change it: the metadata document defines the redirect URIs, and Clerk makes the client public with the consent
screen and PKCE, without device authorization or token exchange. A request that asks for anything else, such as
redirect URIs or `consent_screen_enabled: false`, is rejected. When the instance
already has an implicitly provisioned client for the URL, that client becomes pre-registered and keeps its
stored metadata, and its existing scopes unless `scopes` is non-empty. For a new client, the metadata document is fetched before the response is returned. If the
fetch fails, the client is still registered and `client_id_metadata_document_details.metadata_status` is
`error`. CIMD clients are public and never have a client secret.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="CreateOAuthApplication" method="post" path="/oauth_applications" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)

req = Models::Operations::CreateOAuthApplicationRequest.new(
  client_id_metadata_document_url: 'https://mcp-client.example.com/oauth/client-metadata.json',
  scopes: 'profile email public_metadata'
)
res = s.oauth_applications.create(request: req)

unless res.o_auth_application_with_secret.nil?
  # handle response
end

```

### Parameters

| Parameter                                                                                                     | Type                                                                                                          | Required                                                                                                      | Description                                                                                                   |
| ------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| `request`                                                                                                     | [Models::Operations::CreateOAuthApplicationRequest](../../models/operations/createoauthapplicationrequest.md) | :heavy_check_mark:                                                                                            | The request object to use for the request.                                                                    |

### Response

**[Crystalline::Nilable.new(Models::Operations::CreateOAuthApplicationResponse)](../../models/operations/createoauthapplicationresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 400, 403, 422               | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## get

Fetches the OAuth application whose ID matches the provided `id` in the path.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="GetOAuthApplication" method="get" path="/oauth_applications/{oauth_application_id}" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.oauth_applications.get(oauth_application_id: 'oauth_app_12345')

unless res.o_auth_application.nil?
  # handle response
end

```

### Parameters

| Parameter                       | Type                            | Required                        | Description                     |
| ------------------------------- | ------------------------------- | ------------------------------- | ------------------------------- |
| `oauth_application_id`          | *::String*                      | :heavy_check_mark:              | The ID of the OAuth application |

### Response

**[Crystalline::Nilable.new(Models::Operations::GetOAuthApplicationResponse)](../../models/operations/getoauthapplicationresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 403, 404                    | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## update

Updates an existing OAuth application.

For a client identified by a Client ID Metadata Document (`client_id_metadata_document` is true), only
`name` and `scopes` can be updated. Its metadata document and Clerk define the other values, and a request
that would change one of them is rejected. An empty `scopes`
value resets the client to the instance's default scopes.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="UpdateOAuthApplication" method="patch" path="/oauth_applications/{oauth_application_id}" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.oauth_applications.update(oauth_application_id: 'oauth_app_67890', body: Models::Operations::UpdateOAuthApplicationRequestBody.new(
  scopes: 'profile email public_metadata private_metadata'
))

unless res.o_auth_application.nil?
  # handle response
end

```

### Parameters

| Parameter                                                                                                             | Type                                                                                                                  | Required                                                                                                              | Description                                                                                                           |
| --------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `oauth_application_id`                                                                                                | *::String*                                                                                                            | :heavy_check_mark:                                                                                                    | The ID of the OAuth application to update                                                                             |
| `body`                                                                                                                | [Models::Operations::UpdateOAuthApplicationRequestBody](../../models/operations/updateoauthapplicationrequestbody.md) | :heavy_check_mark:                                                                                                    | N/A                                                                                                                   |

### Response

**[Crystalline::Nilable.new(Models::Operations::UpdateOAuthApplicationResponse)](../../models/operations/updateoauthapplicationresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 400, 403, 404, 422          | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## delete

Deletes the given OAuth application.
This is not reversible.

Deleting a client identified by a Client ID Metadata Document removes it from the instance's pre-registered
clients and revokes its tokens. Unless the instance only allows pre-registered clients, the client's next
OAuth flow provisions it again as an implicitly allowed client.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="DeleteOAuthApplication" method="delete" path="/oauth_applications/{oauth_application_id}" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.oauth_applications.delete(oauth_application_id: 'oauth_app_09876')

unless res.deleted_object.nil?
  # handle response
end

```

### Parameters

| Parameter                                 | Type                                      | Required                                  | Description                               |
| ----------------------------------------- | ----------------------------------------- | ----------------------------------------- | ----------------------------------------- |
| `oauth_application_id`                    | *::String*                                | :heavy_check_mark:                        | The ID of the OAuth application to delete |

### Response

**[Crystalline::Nilable.new(Models::Operations::DeleteOAuthApplicationResponse)](../../models/operations/deleteoauthapplicationresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 403, 404                    | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## upload_logo

Set or replace an OAuth application's logo by uploading an image file.
This endpoint uses the `multipart/form-data` request content type and accepts a file of image type.
The file size cannot exceed 10MB.
Only the following file content types are supported: `image/jpeg`, `image/png`, `image/gif`, `image/webp`.
Clients identified by a Client ID Metadata Document don't support custom logos. Their `client_image_url` is
the logo Clerk imports from the metadata document's `logo_uri`.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="UploadOAuthApplicationLogo" method="put" path="/oauth_applications/{oauth_application_id}/logo" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.oauth_applications.upload_logo(oauth_application_id: '<id>')

unless res.o_auth_application.nil?
  # handle response
end

```

### Parameters

| Parameter                                                                                                                                               | Type                                                                                                                                                    | Required                                                                                                                                                | Description                                                                                                                                             |
| ------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `oauth_application_id`                                                                                                                                  | *::String*                                                                                                                                              | :heavy_check_mark:                                                                                                                                      | The ID of the OAuth application for which to upload a logo                                                                                              |
| `body`                                                                                                                                                  | [Crystalline::Nilable.new(Models::Operations::UploadOAuthApplicationLogoRequestBody)](../../models/operations/uploadoauthapplicationlogorequestbody.md) | :heavy_minus_sign:                                                                                                                                      | N/A                                                                                                                                                     |

### Response

**[Crystalline::Nilable.new(Models::Operations::UploadOAuthApplicationLogoResponse)](../../models/operations/uploadoauthapplicationlogoresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 400, 403, 404, 413, 422     | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## rotate_secret

Rotates the OAuth application's client secret.
When the client secret is rotated, make sure to update it in authorized OAuth clients.
Clients identified by a Client ID Metadata Document are public and have no client secret to rotate.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="RotateOAuthApplicationSecret" method="post" path="/oauth_applications/{oauth_application_id}/rotate_secret" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.oauth_applications.rotate_secret(oauth_application_id: 'oauth_application_12345')

unless res.o_auth_application_with_secret.nil?
  # handle response
end

```

### Parameters

| Parameter                                                             | Type                                                                  | Required                                                              | Description                                                           |
| --------------------------------------------------------------------- | --------------------------------------------------------------------- | --------------------------------------------------------------------- | --------------------------------------------------------------------- |
| `oauth_application_id`                                                | *::String*                                                            | :heavy_check_mark:                                                    | The ID of the OAuth application for which to rotate the client secret |

### Response

**[Crystalline::Nilable.new(Models::Operations::RotateOAuthApplicationSecretResponse)](../../models/operations/rotateoauthapplicationsecretresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 403, 404, 422               | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |

## revoke_token

Revoke both OAuth access token and refresh token for the associated grant for the given OAuth application.
The request may specify either token.
JWT access tokens cannot be revoked.

### Example Usage

<!-- UsageSnippet language="ruby" operationID="RevokeOAuthApplicationToken" method="post" path="/oauth_applications/{oauth_application_id}/revoke_token" -->
```ruby
require 'clerk_sdk_ruby'

Models = ::Clerk::Models
s = ::Clerk::OpenAPIClient.new(
  bearer_auth: '<YOUR_BEARER_TOKEN_HERE>'
)
res = s.oauth_applications.revoke_token(oauth_application_id: '<id>', body: Models::Operations::RevokeOAuthApplicationTokenRequestBody.new(
  token: '<value>'
))

if res.status_code == 200
  # handle response
end

```

### Parameters

| Parameter                                                                                                                       | Type                                                                                                                            | Required                                                                                                                        | Description                                                                                                                     |
| ------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| `oauth_application_id`                                                                                                          | *::String*                                                                                                                      | :heavy_check_mark:                                                                                                              | The ID of the OAuth application for which to revoke the token                                                                   |
| `body`                                                                                                                          | [Models::Operations::RevokeOAuthApplicationTokenRequestBody](../../models/operations/revokeoauthapplicationtokenrequestbody.md) | :heavy_check_mark:                                                                                                              | N/A                                                                                                                             |

### Response

**[Crystalline::Nilable.new(Models::Operations::RevokeOAuthApplicationTokenResponse)](../../models/operations/revokeoauthapplicationtokenresponse.md)**

### Errors

| Error Type                  | Status Code                 | Content Type                |
| --------------------------- | --------------------------- | --------------------------- |
| Models::Errors::ClerkErrors | 400, 403, 404, 422          | application/json            |
| Errors::APIError            | 4XX, 5XX                    | \*/\*                       |