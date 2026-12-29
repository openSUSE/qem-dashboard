# QEM Dashboard API

The QEM Dashboard provides a RESTful API for interacting with incidents, openQA settings, and jobs. The API is documented and validated using the [OpenAPI 3.0 Specification](https://spec.openapis.org/oas/v3.0.0).

## Interactive Documentation

You can explore the API interactively using the built-in **Swagger UI**:

- **Swagger UI:** [/swagger](/swagger)
- **OpenAPI Spec:** [/api/openapi.yaml](/api/openapi.yaml)

The interactive documentation provides detailed information about all available endpoints, request/response schemas, and allows you to test the API directly from your browser.

## REST API

### Base URL

All API requests should be made to the following base URL:

```
/api
```

### Authentication

All writable API endpoints use previously configured access tokens for authentication. These tokens are passed with every request
via the `Authorization` header.

`GET` requests don't need `Authorization` header.

```
PUT /api/incidents
Authorization: Token configured_access_token_here
Accept: application/json
```

Authentication failures will result in a `403` response.

```
HTTP/1.1 403 Forbidden
Content-Length: 123
Content-Type: application/json
{
  "error": "Permission denied"
}
```

### JSON

The API uses the [JSON](https://tools.ietf.org/html/rfc8259) format whenever possible. Some endpoints will however
support multiple representations through content negotiation. So you should explicitly request JSON with an
`Accept: application/json` header, or you might for example receive HTML instead.

### Failures

Validation failures and the like will be signaled with a `4xx` or `5xx` response code. When possible additional details
will be included in JSON format.

```
HTTP/1.1 400 Bad Request
Content-Length: 123
Content-Type: application/json
{
  "error": "Incidents do not match the JSON schema: ..."
}
```

### Compression

All responses larger than `860` bytes will be automatically `gzip` compressed for user-agents that include an
`Accept-Encoding: gzip` header with their requests.

```
HTTP/1.1 200 Ok
Content-Length: 123
Content-Type: application/json
Vary: Accept-Encoding
Content-Encoding: gzip
...gzip binary data...
```

### Incidents

An incident is uniquely identified by the combination of its `number`, `project` and `type`. The same number may be
used by several incidents as long as they belong to different projects or types (e.g. a git PR number reused across
repositories). Every incident must have a non-empty `project` and `type`.

Endpoints addressing a single incident by number therefore require both the `project` and the `type`.

Product increments are published as incidents with `type=increment`. Their false positives are waived in
openQA with `force_result`; `@review:acceptable_for` remarks have no effect on them.

`GET /api/incidents`

All active incidents in JSON format. `increment` incidents are omitted unless requested with `type=increment`.

**Request parameters:**

- `type` (optional): Only list incidents of this type.

**Request body:**

None

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
[
  {
    "number": 16860,
    "project": "SUSE:Maintenance:16860",
    "packages": ["salt", "cobbler", "spacecmd", "mgr-daemon", "spacewalk-abrt", "yum-rhn-plugin"],
    "channels": ["SUSE:SLE-12-SP4:Update"],
    "rr_number": 228241,
    "inReview": true,
    "inReviewQAM": true,
    "approved": false,
    "emu": true,
    "isActive": true,
    "embargoed": false,
    "priority": 500
  },
  ...
]
```

---

`GET /api/incidents/<incident_number>`

Get a specific incident in JSON format, including inactive or historical ones.

**Request parameters:**

- `project` (required): The project of the incident.

- `type` (required): The type of the incident.

**Request body:**

None

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
{
  "number": 16860,
  "project": "SUSE:Maintenance:16860",
  "packages": ["salt", "cobbler", "spacecmd", "mgr-daemon", "spacewalk-abrt", "yum-rhn-plugin"],
  "channels": ["SUSE:SLE-12-SP4:Update"],
  "rr_number": 228241,
  "inReview": true,
  "inReviewQAM": true,
  "approved": false,
  "emu": true,
  "isActive": true,
  "embargoed": false,
  "priority": 500
}
```

---

`PATCH /api/incidents`

Update incident data from IBS/SMELT.

The body is the complete set of incidents for the covered types: incidents of those types that are missing from it
are deactivated, and every incident in the body is stored with its own `isActive`. Incidents are matched on their
`number`, `project` and `type`. For `git` the scope is narrowed to the projects present in the body, so `git` incidents
of other projects are left untouched.

**Request parameters:**

- `type` (repeatable, optional): the incident types this batch covers. Defaults to `smelt`.

**Request body:**

```
[
  {
    "number": 16860,
    "project": "SUSE:Maintenance:16860",
    "packages": ["salt", "cobbler", "spacecmd", "mgr-daemon", "spacewalk-abrt", "yum-rhn-plugin"],
    "channels": ["SUSE:SLE-12-SP4:Update"],
    "rr_number": null,
    "inReview": true,
    "inReviewQAM": true,
    "approved": false,
    "emu": true,
    "isActive": true,
    "embargoed": false,
    "priority": 500
  },
  ...
]
```

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
{
  "message": "Ok"
}
```

`PATCH /api/incidents/<incident_number>`

Update a specific incident with data from IBS/SMELT. All other incidents will not be affected.

**Request parameters:**

None

**Request body:**

```
{
  "number": 16860,
  "project": "SUSE:Maintenance:16860",
  "packages": ["salt", "cobbler", "spacecmd", "mgr-daemon", "spacewalk-abrt", "yum-rhn-plugin"],
  "channels": ["SUSE:SLE-12-SP4:Update"],
  "rr_number": null,
  "inReview": true,
  "inReviewQAM": true,
  "approved": false,
  "emu": true,
  "isActive": true,
  "embargoed": false,
  "priority": 500
}
```

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
{
  "message": "Ok"
}
```

### Incident openQA settings

`GET /api/incident_settings/<incident_number>`

Get incident openQA settings.

**Request parameters:**

- `project` (required): The project of the incident.

- `type` (required): The type of the incident.

**Request body:**

None

**Response**

```
[
  {
    "id": 7,
    "incident": 16860,
    "project": "SUSE:Maintenance:16860",
    "type": "smelt",
    "version": "12-SP2",
    "flavor": "Server-DVD-HA-Incidents-Install",
    "arch": "x86_64",
    "withAggregate": true,
    "settings": {
      "DISTRI": "sle",
      "VERSION": "12-SP2"
      ...
    }
  },
  ...
]
```

---

`PUT /api/incident_settings`

Add or update incident openQA settings. Returns the internal dashboard id required for the creation of jobs.

**Request parameters:**

None

**Request body:**

```
{
  "incident": 16860,
  "project": "SUSE:Maintenance:16860",
  "type": "smelt",
  "version": "12-SP2",
  "flavor": "Server-DVD-HA-Incidents-Install",
  "arch": "x86_64",
  "withAggregate": true,
  "settings": {
    "DISTRI": "sle",
    "VERSION": "12-SP2"
    ...
  }
}
```

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
{
  "message": "Ok",
  "id": 7
}
```

### Update openQA settings

`GET /api/update_settings/<incident_number>`

Get update openQA settings.

**Request parameters:**

- `project` (required): The project of the incident.

- `type` (required): The type of the incident.

**Request body:**

None

**Response**

```
[
  {
    "id": 23,
    "incidents": [{"number": 16861, "project": "SUSE:Maintenance:16861", "type": "smelt"}],
    "product": "SLES-15-GA",
    "arch": "x86_64",
    "build": "20201107-1",
    "repohash": "d5815a9f8aa482ec8288508da27a9d36",
    "settings": {
      "DISTRI": "sle",
      "VERSION": "15-SP2"
      ...
    }
  },
  ...
]
```

---

`GET /api/update_settings`

Get update openQA settings matching the given search parameters. Newest settings first.

**Request parameters:**

- `product` (required): Settings need to be for this product.

- `arch` (required): Settings need to be for this architecture.

- `limit` (optional): Limit the number of results, defaults to `50`.

```
GET /api/update_settings?product=SLES-15-GA&arch=x86_64
Authorization: Token configured_access_token_here
Accept: application/json
```

**Request body:**

None

**Response**

```
[
  {
    "id": 1,
    "incidents": [{"number": 16861, "project": "SUSE:Maintenance:16861", "type": "smelt"}],
    "product": "SLES-15-GA",
    "arch": "x86_64",
    "build": "20201107-1",
    "repohash": "d5815a9f8aa482ec8288508da27a9d36",
    "settings": {
      "DISTRI": "sle",
      "VERSION": "15-SP2"
      ...
    }
  },
  ...
]
```

---

`PUT /api/update_settings`

Add update openQA settings. Returns the internal dashboard id required for the creation of jobs. Each entry of
`incidents` requires `number`, `project` and `type`.

**Request parameters:**

None

**Request body:**

```
{
  "incidents": [{"number": 16861, "project": "SUSE:Maintenance:16861", "type": "smelt"}],
  "product": "SLES-15-GA",
  "arch": "x86_64",
  "build": "20201107-1",
  "repohash": "d5815a9f8aa482ec8288508da27a9d36",
  "settings": {
    "DISTRI": "sle",
    "VERSION": "15-SP2"
    ...
  }
}
```

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
{
  "message": "Ok",
  "id": 23
}
```

### openQA jobs

`GET /api/jobs/<job_id>`

Get openQA job.

**Request parameters:**

None

**Request body:**

None

**Response**

```
{
  "job_id": 4953193,
  "incident_settings": null,
  "update_settings": 23,
  "name": "mau-webserver@64bit",
  "job_group": "Maintenance: SLE 12 SP5 Incidents",
  "group_id": 282,
  "status": "passed",
  "distri": "sle",
  "flavor": "Server-DVD-Incidents",
  "arch": "x86_64",
  "version": "12-SP5",
  "build": ":16860:wpa_supplicant",
  "obsolete": false
}
```

---

`PUT /api/jobs`

Add or update openQA job. The job is required to reference either `incident_settings` or `update_settings` with their
respective internal dashboard id.

**Request parameters:**

None

**Request body:**

```
{
  "job_id": 4953193,
  "incident_settings": null,
  "update_settings": 23,
  "name": "mau-webserver@64bit",
  "job_group": "Maintenance: SLE 12 SP5 Incidents",
  "group_id": 282,
  "status": "passed",
  "distri": "sle",
  "flavor": "Server-DVD-Incidents",
  "arch": "x86_64",
  "version": "12-SP5",
  "build": ":16860:wpa_supplicant"
}
```

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
{
  "message": "Ok"
}
```

---

`PATCH /api/jobs/<job_id>`

Update job information that commonly changes during its lifetime.

**Request parameters:**

None

**Request body:**

```
{
  "obsolete": true
}
```

**Response:**

```
HTTP/1.1 200 OK
Content-Length: 123
Content-Type: application/json
{
  "message": "Ok"
}
```

---

`GET /api/jobs/incident/<incident_settings>`

Get openQA jobs by incident_settings.

**Request parameters:**

None

**Request body:**

None

**Response:**

```
[
  {
    "job_id": 4953193,
    "incident_settings": 23,
    "update_settings": null,
    "name": "mau-webserver@64bit",
    "job_group": "Maintenance: SLE 12 SP5 Incidents",
    "group_id": 282,
    "status": "passed",
    "distri": "sle",
    "flavor": "Server-DVD-Incidents",
    "arch": "x86_64",
    "version": "12-SP5",
    "build": ":16860:wpa_supplicant"
  },
  ...
]
```

---

`GET /api/jobs/update/<update_settings>`

Get openQA jobs by update_settings.

**Request parameters:**

None

**Request body:**

None

**Response:**

```
[
  {
    "job_id": 4953193,
    "incident_settings": null,
    "update_settings": 23,
    "name": "mau-webserver@64bit",
    "job_group": "Maintenance: SLE 12 SP5 Incidents",
    "group_id": 282,
    "status": "passed",
    "distri": "sle",
    "flavor": "Server-DVD-Incidents",
    "arch": "x86_64",
    "version": "12-SP5",
    "build": ":16860:wpa_supplicant"
  },
  ...
]
```

#### Remarks on openQA jobs

`GET /api/jobs/<job_id>/remarks`

List remarks on an openQA job.

**Request parameters:**

None

**Request body:**

None

**Response:**

```
{
  "remarks": [
    {
      "text": "foo",
      "incident": 1234,
      "project": "SUSE:Maintenance:1234",
      "type": "smelt"
    },
    {
      "text": "bar",
      "incident": 5678,
      "project": "products/SLFO",
      "type": "git"
    }
    ...
  ]
}
```

---

`PATCH /api/jobs/<job_id>/remarks`

Creates or updates a remark on an openQA job, possibly incident-specific.

Only one remark can exist per incident.

**Request parameters:**

- `incident_number` (optional): The incident number if the remark is incident-specific.

- `project` (required with `incident_number`): The project of the incident.

- `type` (required with `incident_number`): The type of the incident.

- `text` (optional): The remark text, defaults to an empty text.

**Request body:**

The same fields may alternatively be sent as a JSON object; request parameters take precedence.

**Response:**

```
{
  "message": "Ok"
}
```
