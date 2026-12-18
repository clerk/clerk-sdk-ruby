# OAuthApplicationMetadataStatus

The outcome of the last metadata document fetch, or `metadata_unavailable` when no fetched document backs the client.


## Example Usage

```ruby
require "clerk-sdk-ruby"

value = OAuthApplicationMetadataStatus::OK
```


## Values

| Name                   | Value                  |
| ---------------------- | ---------------------- |
| `OK`                   | ok                     |
| `ERROR`                | error                  |
| `METADATA_UNAVAILABLE` | metadata_unavailable   |