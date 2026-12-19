# OrganizationCursorPage

A page of organizations from `GET /v1/organizations` with `pagination=cursor`.


## Fields

| Field                                                                                                   | Type                                                                                                    | Required                                                                                                | Description                                                                                             |
| ------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| `data`                                                                                                  | Crystalline::Array<[Models::Components::Organization](../../models/shared/organization.md)>             | :heavy_check_mark:                                                                                      | N/A                                                                                                     |
| `cursor`                                                                                                | [Models::Components::OrganizationCursorPageCursor](../../models/shared/organizationcursorpagecursor.md) | :heavy_check_mark:                                                                                      | Cursor information for pagination.                                                                      |