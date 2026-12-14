# OIDC Logout Types

Each application has its own session. Keycloak also has an SSO session, which lets you sign into other applications without entering credentials
again. 

Ending the Keycloak session does not automatically erase every application's
session.

| Mechanism | Direction | Main job |
| --- | --- | --- |
| RP-initiated | Application -> browser -> Keycloak | Request to end the Keycloak session |
| Front-channel | Keycloak -> browser -> applications | Notify applications through the browser |
| Back-channel | Keycloak -> application servers | Notify applications directly |

**These mechanisms can work together:**

Application starts RP-initiated logout -> Keycloak notifies other applications using front-channel and/or back-channel logout.

### 1. RP-initiated: the application asks Keycloak to log out

```text
Click logout in app A
  -> app A clears its local session
  -> browser redirects to Keycloak's logout endpoint
  -> Keycloak ends the SSO session
  -> browser optionally returns to an approved application URL
```

- `id_token_hint`: identifies the session; 
- `post_logout_redirect_uri`: the return address.
- Other applications can remain signed in unless they receive a logout
  notification or later discover that their Keycloak session has ended.

### 2. Front-channel: Keycloak notifies applications through the browser

```text
Keycloak ends the SSO session
  -> Keycloak return HTML pages in iframes of other app logout page. 
     Other app logout URLs must already be registered in Keycloak.
  -> browser loads those logout pages, typically in iframes
  -> app A and app B clear their matching local sessions
```

- Each application must implement a front-channel logout endpoint registered
  with Keycloak.
- The browser must reach those endpoints. Browser privacy restrictions and
  blocked third-party cookies/content can interfere.


### 3. Back-channel: Keycloak notifies application servers directly

```text
Keycloak ends the SSO session
  -> Keycloak POSTs a signed logout token to registered application endpoints
  -> each application verifies the token and invalidates matching sessions
  -> the browser's next request is no longer authenticated
```

- Each application must support back-channel logout and session invalidation.
- Keycloak needs network access to the endpoint and must trust its HTTPS
  certificate. Notification does not depend on browser cookies or iframes.
- It cannot directly delete a browser cookie. The application must stop
  accepting the session represented by that cookie.
- Delivery can fail if an application is unreachable; it is not a guarantee
  of immediate logout everywhere. Already-issued access tokens may remain
  usable until expiry unless the resource server performs additional checks.

## Homelab authentication and logout

| Application | OIDC support | Login | Logout |
| --- | --- | --- | --- |
| Argo CD | Native | Keycloak OIDC | RP-initiated logout clears the Argo CD session and the Keycloak SSO session. |
| Grafana | Native | Keycloak Generic OAuth/OIDC | RP-initiated logout clears the Grafana session and the Keycloak SSO session. |
| pgAdmin | Native | Keycloak OIDC | RP-initiated logout clears the pgAdmin session and the Keycloak SSO session. |
| LiteLLM | Native | Keycloak Generic OIDC | RP-initiated logout clears the LiteLLM session and the Keycloak SSO session. |
| Prometheus | No native OIDC | Keycloak through OAuth2 Proxy | OAuth2 Proxy RP-initiated logout at `/oauth2/sign_out`; Prometheus has no logout button. |
| Longhorn | No native OIDC | Keycloak through OAuth2 Proxy | OAuth2 Proxy RP-initiated logout at `/oauth2/sign_out`; Longhorn has no logout button. |
| PostgreSQL | No | PostgreSQL credentials and service secrets | Database connections end independently of browser and Keycloak sessions. |

None of these applications currently receives standards-compliant OIDC
front-channel or back-channel logout. Logging out clears the current application
and Keycloak sessions, but may not immediately clear sessions already open in
other applications.

`kubectl` login: kubernetes API accepts Keycloak OIDC tokens then applies Kubernetes RBAC. 

`kubectl` logout: clears local credential or token cache, separate from browser logout.

### For App using Oauth2 Proxy without a Logout button

Generate logout URL with ID-token injection for Oauth2 Proxy:

``` powershell
function Get-HomelabLogoutUrl($app) {
    $returnUrl = [uri]::EscapeDataString("https://${app}.lab/")
    $keycloak = "https://auth.lab/realms/homelab/protocol/openid-connect/logout?id_token_hint={id_token}&post_logout_redirect_uri=$returnUrl"
    $rd = [uri]::EscapeDataString($keycloak)
    "https://${app}.lab/oauth2/sign_out?rd=$rd"
}

Get-HomelabLogoutUrl "prometheus"
Get-HomelabLogoutUrl "longhorn"
```
