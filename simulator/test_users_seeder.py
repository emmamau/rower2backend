import argparse
import asyncio
import re
import unicodedata
from typing import Dict, Any, List, Optional, Tuple
import aiohttp
from store import SimulatorStore

# 30 identités réalistes : index pair -> M, index impair -> F (cohérent avec le sexe envoyé)
REAL_IDENTITIES = {
    1: ("Léa", "Martin"), 2: ("Lucas", "Bernard"), 3: ("Emma", "Dubois"), 4: ("Hugo", "Thomas"),
    5: ("Chloé", "Robert"), 6: ("Louis", "Richard"), 7: ("Manon", "Petit"), 8: ("Gabriel", "Durand"),
    9: ("Camille", "Leroy"), 10: ("Arthur", "Moreau"), 11: ("Inès", "Simon"), 12: ("Jules", "Laurent"),
    13: ("Sarah", "Lefebvre"), 14: ("Raphaël", "Michel"), 15: ("Jade", "Garcia"), 16: ("Nathan", "David"),
    17: ("Louise", "Bertrand"), 18: ("Adam", "Roux"), 19: ("Alice", "Vincent"), 20: ("Maxime", "Fournier"),
    21: ("Juliette", "Morel"), 22: ("Théo", "Girard"), 23: ("Clara", "André"), 24: ("Antoine", "Lefèvre"),
    25: ("Océane", "Mercier"), 26: ("Paul", "Dupont"), 27: ("Margaux", "Lambert"), 28: ("Tom", "Bonnet"),
    29: ("Pauline", "François"), 30: ("Baptiste", "Martinez"),
}

def build_plus_numbered_email(base_email: str, index: int) -> str:
    """
    Transforms a base email like 'emmanuel.maurice@gmail.com' (or 'emmanuel.maurice+01@gmail.com')
    into 'emmanuel.maurice+01@gmail.com' for index=1, 'emmanuel.maurice+02@gmail.com' for index=2, etc.
    """
    clean = (base_email or "emmanuel.maurice@gmail.com").strip().lower()
    if "@" not in clean:
        clean = f"{clean}@gmail.com"
    local_part, domain = clean.split("@", 1)
    # Strip any existing '+...' suffix from the local part so user can paste either base or +01 email
    base_local = local_part.split("+", 1)[0].strip() or "emmanuel.maurice"
    domain = domain.strip() or "gmail.com"
    return f"{base_local}+{index:02d}@{domain}"


def _slugify_login_part(value: str) -> str:
    """Normalizes a name part to lowercase ASCII characters allowed in backend logins."""
    normalized = unicodedata.normalize("NFKD", (value or "").strip())
    ascii_only = "".join(ch for ch in normalized if not unicodedata.combining(ch))
    cleaned = re.sub(r"[^a-zA-Z0-9_-]+", "_", ascii_only.lower())
    return re.sub(r"_+", "_", cleaned).strip("_-")


def build_human_login(first_name: str, last_name: str, fallback_login: str = "") -> str:
    """
    Builds a backend-compatible legacy human login ('prenom_nom', 3-32 chars of [a-zA-Z0-9_-])
    from a first and last name, falling back to fallback_login if invalid.
    """
    first_part = _slugify_login_part(first_name)
    last_part = _slugify_login_part(last_name)
    parts = [p for p in (first_part, last_part) if p]
    candidate = "_".join(parts)[:32].rstrip("_-")
    if len(candidate) >= 3 and re.fullmatch(r"[a-zA-Z0-9_-]{3,32}", candidate):
        return candidate
    return fallback_login


def build_pseudo_login(first_name: str, watch_index: int, fallback_login: str = "") -> str:
    """
    Builds a backend-compatible pseudonym login ('prenom_XX', 3-32 chars of [a-zA-Z0-9_-])
    from a first name and a 2-digit watch number, falling back to fallback_login if invalid.
    """
    first_part = _slugify_login_part(first_name)
    if not first_part:
        return fallback_login
    suffix = f"_{watch_index:02d}"
    max_first_len = 32 - len(suffix)
    stem = first_part[:max_first_len].rstrip("_-")
    if not stem:
        return fallback_login
    candidate = f"{stem}{suffix}"
    if len(candidate) >= 3 and re.fullmatch(r"[a-zA-Z0-9_-]{3,32}", candidate):
        return candidate
    return fallback_login


async def _try_obtain_admin_token(
    session: aiohttp.ClientSession,
    backend_url: str,
    admin_login: Optional[str] = None,
    admin_password: Optional[str] = None,
) -> Optional[str]:
    """
    Tries to authenticate as an administrator using either explicitly provided credentials
    or the platform's default admin accounts so we can repair passwordless accounts
    or force Club / Élite subscription plan.
    """
    candidates = []
    if admin_login and admin_password:
        candidates.append((admin_login.strip(), admin_password))
    candidates.extend([
        ("Admin_RowerRace", "RowerAdmin2026!"),
        ("EmmaRacer", "EmmaRacer2026!"),
    ])
    seen = set()
    for login, pwd in candidates:
        if not login or not pwd or (login, pwd) in seen:
            continue
        seen.add((login, pwd))
        try:
            async with session.post(
                f"{backend_url}/api/user/login",
                json={"login": login, "password": pwd},
            ) as resp:
                if resp.status == 200:
                    data = await resp.json()
                    tok = data.get("token") or (data.get("user") or {}).get("token")
                    is_adm = data.get("isAdmin") or (data.get("user") or {}).get("isAdmin") or data.get("role") == "ADMIN"
                    if tok and is_adm:
                        return tok
        except Exception:
            pass
    return None


async def _try_single_register_or_login(
    session: aiohttp.ClientSession,
    backend_url: str,
    candidate_login: str,
    pwd: str,
    reg_payload: Dict[str, Any],
    reg_headers: Dict[str, str],
) -> Tuple[Optional[str], str, str, int]:
    """Attempts to register a candidate login, or log in with pwd if already registered."""
    reg_url = f"{backend_url}/api/user/register"
    login_url = f"{backend_url}/api/user/login"
    payload = {**reg_payload, "login": candidate_login}
    reg_status = 0
    async with session.post(reg_url, json=payload, headers=reg_headers) as resp:
        reg_status = resp.status
        if resp.status in (200, 201):
            data = await resp.json()
            token = data.get("token") or (data.get("user") or {}).get("token")
            return token, "", "", reg_status
        reg_err_msg = f"HTTP {resp.status}"
        try:
            err_body = await resp.json()
            reg_err_msg = err_body.get("message") or err_body.get("error") or reg_err_msg
        except Exception:
            pass

    async with session.post(login_url, json={"login": candidate_login, "password": pwd}, headers=reg_headers) as lresp:
        if lresp.status == 200:
            ldata = await lresp.json()
            token = ldata.get("token") or (ldata.get("user") or {}).get("token")
            return token, "", "", reg_status
        login_err_msg = f"HTTP {lresp.status}"
        try:
            l_err_body = await lresp.json()
            login_err_msg = l_err_body.get("message") or l_err_body.get("error") or login_err_msg
        except Exception:
            pass
    return None, reg_err_msg, login_err_msg, reg_status


async def _register_or_login_account(
    session: aiohttp.ClientSession,
    backend_url: str,
    base_login: str,
    pwd: str,
    reg_payload: Dict[str, Any],
    reg_headers: Dict[str, str],
    human_login: bool,
    admin_token: Optional[str],
) -> Tuple[str, Optional[str], Optional[str]]:
    """
    Registers or logs in an account. When human_login is True and the base login is already
    taken with another password (HTTP 409), tries numbered variants (_31.._99 on the first-name
    stem) before falling back to admin password repair.
    """
    token, reg_err, login_err, reg_status = await _try_single_register_or_login(
        session, backend_url, base_login, pwd, reg_payload, reg_headers
    )
    if token:
        return base_login, token, None

    if human_login and reg_status == 409:
        stem = re.sub(r"_\d{2}$", "", base_login)[:29].rstrip("_-") or base_login[:29].rstrip("_-")
        for suffix in range(31, 100):
            suffixed = f"{stem}_{suffix:02d}"
            token, s_reg_err, s_login_err, s_reg_status = await _try_single_register_or_login(
                session, backend_url, suffixed, pwd, reg_payload, reg_headers
            )
            if token:
                return suffixed, token, None
            reg_err, login_err = s_reg_err or reg_err, s_login_err or login_err
            if s_reg_status != 409:
                break

    if admin_token:
        adm_headers = {"Content-Type": "application/json", "Authorization": f"Bearer {admin_token}"}
        async with session.patch(
            f"{backend_url}/api/admin/users/{base_login}/password",
            json={"newPassword": pwd},
            headers=adm_headers,
        ) as presp:
            if presp.status == 200:
                async with session.post(
                    f"{backend_url}/api/user/login",
                    json={"login": base_login, "password": pwd},
                    headers=reg_headers,
                ) as lresp2:
                    if lresp2.status == 200:
                        ldata2 = await lresp2.json()
                        token = ldata2.get("token") or (ldata2.get("user") or {}).get("token")
                        if token:
                            return base_login, token, None

    return base_login, None, f"création ({reg_err}) / login ({login_err})"


async def seed_and_pair_test_users(
    store: SimulatorStore,
    count: int = 30,
    common_password: str = "RowerTest2026!",
    login_prefix: str = "test_runner_",
    base_email: str = "emmanuel.maurice@gmail.com",
    only_enabled: bool = False,
    real_names: bool = False,
    human_login: bool = False,
    subscription_tier: str = "club_elite",
    admin_login: Optional[str] = None,
    admin_password: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Creates real subscriber user accounts on the platform with a common password,
    activates their 'club_elite' subscription so they have full subscriber permissions in the frontend,
    generates their pairing codes, and automatically pairs the virtual watches.
    """
    backend_url = store.backend_url
    timeout = aiohttp.ClientTimeout(total=15.0)
    paired_count = 0
    subscribed_count = 0
    authenticated_count = 0
    errors: List[str] = []
    pwd = (common_password or "RowerTest2026!").strip()
    prefix = (login_prefix or "test_runner_").strip()
    clean_base_email = (base_email or "emmanuel.maurice@gmail.com").strip()
    target_tier = (subscription_tier or "club_elite").strip().lower()
    effective_real_names = bool(real_names or human_login)

    target_count = max(1, min(store.count, count))

    connector = aiohttp.TCPConnector(force_close=True)
    async with aiohttp.ClientSession(timeout=timeout, connector=connector) as session:
        admin_token = await _try_obtain_admin_token(session, backend_url, admin_login, admin_password)

        for i in range(1, target_count + 1):
            watch = store.get_watch(i)
            if not watch:
                continue
            if only_enabled and not watch.is_enabled:
                continue

            default_login = f"{prefix}{i:02d}"
            email = build_plus_numbered_email(clean_base_email, i)
            first_name = "Rameur"
            last_name = f"Test {i:02d}"
            if effective_real_names and i in REAL_IDENTITIES:
                first_name, last_name = REAL_IDENTITIES[i]
            login = (
                build_pseudo_login(first_name, i, default_login)
                if (human_login and i in REAL_IDENTITIES)
                else default_login
            )

            # 1. Register or Login (using a distinct X-Forwarded-For IP per virtual watch so registerRateLimiter 3/hour/IP is respected naturally)
            token = None
            virtual_ip = f"10.240.{(i // 250) % 255}.{(i % 250) + 1}"
            reg_headers = {
                "Content-Type": "application/json",
                "X-Forwarded-For": virtual_ip,
                "X-Real-IP": virtual_ip,
            }
            if store.load_test_key:
                reg_headers["x-load-test-key"] = store.load_test_key

            reg_payload = {
                "login": login,
                "email": email,
                "password": pwd,
                "prenom": first_name,
                "firstName": first_name,
                "nom": last_name,
                "lastName": last_name,
                "anneeNaissance": 1990 + (i % 15),
                "birthYear": 1990 + (i % 15),
                "sexe": "M" if i % 2 == 0 else "F",
                "gender": "M" if i % 2 == 0 else "F",
                "pays": "FR",
                "country": "FR",
            }

            try:
                login, token, err_detail = await _register_or_login_account(
                    session=session,
                    backend_url=backend_url,
                    base_login=login,
                    pwd=pwd,
                    reg_payload=reg_payload,
                    reg_headers=reg_headers,
                    human_login=human_login,
                    admin_token=admin_token,
                )
                if err_detail:
                    errors.append(f"Montre {i} ({login}): {err_detail}")
            except Exception as e:
                errors.append(f"Montre {i} ({login}): enregistrement échoué ({e})")

            if token:
                authenticated_count += 1

            # 1b. Activate subscriber plan (Club / Élite) via admin plan endpoint
            is_subscribed = False
            if admin_token:
                try:
                    adm_headers = {"Content-Type": "application/json", "Authorization": f"Bearer {admin_token}"}
                    async with session.patch(
                        f"{backend_url}/api/admin/users/{login}/plan",
                        json={"subscriptionTier": target_tier},
                        headers=adm_headers,
                    ) as adm_sub_resp:
                        if adm_sub_resp.status == 200:
                            is_subscribed = True
                            subscribed_count += 1
                except Exception:
                    pass

            # 2. Generate 6-character Garmin pairing code for this user (works both with and without JWT token)
            pair_code_url = f"{backend_url}/api/garmin/pairing-code"
            headers = {
                "Content-Type": "application/json",
                "x-garmin-signature": "CIQ_OFFICIAL_ROWER_V1",
                "x-device-id": watch.device_id
            }
            if store.load_test_key:
                headers["x-load-test-key"] = store.load_test_key
            if token:
                headers["Authorization"] = f"Bearer {token}"

            pairing_code = None
            try:
                async with session.post(pair_code_url, json={"userId": login}, headers=headers) as c_resp:
                    if c_resp.status == 200:
                        c_data = await c_resp.json()
                        pairing_code = c_data.get("pairingCode")
                    else:
                        errors.append(f"Montre {i}: pairing-code HTTP {c_resp.status}")
                        continue
            except Exception as e:
                errors.append(f"Montre {i}: génération code pairing échouée ({e})")
                continue

            if not pairing_code:
                errors.append(f"Montre {i}: code appairage introuvable")
                continue

            # 3. Simulate watch submitting the pairing code
            pair_watch_url = f"{backend_url}/api/garmin/pair"
            try:
                pair_payload = {
                    "pairingCode": pairing_code,
                    "deviceId": watch.device_id
                }
                pair_headers = {
                    "Content-Type": "application/json",
                    "x-garmin-signature": "CIQ_OFFICIAL_ROWER_V1",
                    "x-device-id": watch.device_id
                }
                if store.load_test_key:
                    pair_headers["x-load-test-key"] = store.load_test_key

                async with session.post(pair_watch_url, json=pair_payload, headers=pair_headers) as p_resp:
                    if p_resp.status == 200:
                        p_data = await p_resp.json()
                        dev_token = p_data.get("deviceToken")
                        watch.user_id = login
                        watch.user_name = f"{first_name} {last_name}" if effective_real_names else f"{first_name} {i:02d}"
                        watch.device_token = dev_token
                        watch.is_paired = True
                        watch.error_message = None
                        paired_count += 1
                    else:
                        errors.append(f"Montre {i}: appairage HTTP {p_resp.status}")
            except Exception as e:
                errors.append(f"Montre {i}: validation appairage échouée ({e})")

    store.save()
    sample_email = build_plus_numbered_email(clean_base_email, 1)
    return {
        "success": paired_count > 0,
        "paired_count": paired_count,
        "authenticated_count": authenticated_count,
        "subscribed_count": subscribed_count,
        "subscription_tier": target_tier,
        "total": target_count,
        "password": pwd,
        "prefix": prefix,
        "base_email": clean_base_email,
        "errors": errors[:5],
        "message": (
            f"{paired_count}/{target_count} montres appairées • "
            f"{authenticated_count} comptes connectables • "
            f"{subscribed_count} abonnés Club/Élite ({sample_email}..., mdp : {pwd}) !"
        )
    }


async def reset_and_recreate_test_users(
    store: SimulatorStore,
    admin_login: str,
    admin_password: str,
    count: int = 30,
    common_password: str = "RowerTest2026!",
    login_prefix: str = "test_runner_",
    base_email: str = "emmanuel.maurice@gmail.com",
    only_enabled: bool = False,
    real_names: bool = False,
    human_login: bool = False,
) -> Dict[str, Any]:
    """
    Deletes every simulator test account (via the admin API), clears the local watch pairings,
    then recreates all accounts and re-pairs every virtual watch.
    """
    backend_url = store.backend_url
    prefix = (login_prefix or "test_runner_").strip()
    target_count = max(1, min(store.count, count))
    timeout = aiohttp.ClientTimeout(total=15.0)
    errors: List[str] = []
    deleted = 0
    not_found = 0

    # 1. Admin authentication
    admin_token = None
    try:
        connector = aiohttp.TCPConnector(force_close=True)
        async with aiohttp.ClientSession(timeout=timeout, connector=connector) as session:
            async with session.post(f"{backend_url}/api/user/login", json={"login": admin_login, "password": admin_password}) as resp:
                if resp.status == 200:
                    d = await resp.json()
                    admin_token = d.get("token") or (d.get("user") or {}).get("token")
            if not admin_token:
                return {"success": False, "message": "Connexion admin refusée : suppression annulée (aucun compte modifié).", "errors": []}

            headers = {"Authorization": f"Bearer {admin_token}"}
            if store.load_test_key:
                headers["x-load-test-key"] = store.load_test_key

            # 2. Delete accounts ( both current watch user_id if different and target prefix01..count )
            logins_to_delete: List[str] = []
            for i in range(1, target_count + 1):
                w = store.get_watch(i)
                if w and w.user_id and w.user_id.strip():
                    uid = w.user_id.strip()
                    if uid not in logins_to_delete:
                        logins_to_delete.append(uid)
                target_login = f"{prefix}{i:02d}"
                if target_login not in logins_to_delete:
                    logins_to_delete.append(target_login)
                if human_login and i in REAL_IDENTITIES:
                    for candidate in (
                        build_pseudo_login(REAL_IDENTITIES[i][0], i, fallback_login=target_login),
                        build_human_login(*REAL_IDENTITIES[i], fallback_login=target_login),
                    ):
                        if candidate not in logins_to_delete:
                            logins_to_delete.append(candidate)

            for login in logins_to_delete:
                if login.lower() == admin_login.lower():
                    continue
                try:
                    async with session.delete(f"{backend_url}/api/admin/users/{login}", headers=headers) as dresp:
                        if dresp.status == 200:
                            deleted += 1
                        elif dresp.status == 404:
                            not_found += 1
                        else:
                            errors.append(f"Suppression {login}: HTTP {dresp.status}")
                except Exception as e:
                    errors.append(f"Suppression {login}: {e}")
    except Exception as e:
        return {"success": False, "message": f"Erreur suppression : {e}", "errors": [str(e)]}

    # 3. Clear local pairing state
    for i in range(1, target_count + 1):
        w = store.get_watch(i)
        if not w:
            continue
        if only_enabled and not w.is_enabled:
            continue
        w.user_id = None
        w.user_name = None
        w.device_token = None
        w.is_paired = False
        w.is_simulating = False
    store.save()

    # 4. Recreate accounts and re-pair
    res = await seed_and_pair_test_users(
        store, count=count, common_password=common_password,
        login_prefix=login_prefix, base_email=base_email,
        only_enabled=only_enabled, real_names=bool(real_names or human_login),
        human_login=human_login,
        admin_login=admin_login, admin_password=admin_password,
    )
    res["deleted"] = deleted
    res["not_found"] = not_found
    res["errors"] = (errors + res.get("errors", []))[:8]
    res["message"] = f"{deleted} comptes supprimés ({not_found} absents). " + res["message"]
    return res

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Seed test users with common password and auto-pair virtual watches")
    parser.add_argument("--count", type=int, default=30, help="Number of test users to create (1-30)")
    parser.add_argument("--password", type=str, default="RowerTest2026!", help="Common password for test users")
    parser.add_argument("--prefix", type=str, default="test_runner_", help="Login prefix (e.g. test_runner_)")
    parser.add_argument("--email", type=str, default="emmanuel.maurice@gmail.com", help="Base email (generates base+01@domain, base+02@domain, ...)")
    parser.add_argument("--real-names", action="store_true", help="Use realistic first/last names")
    parser.add_argument("--human-login", action="store_true", help="Use pseudonym logins (prenom_XX) derived from first names and watch numbers")
    parser.add_argument("--backend", type=str, default=None, help="Target backend URL override")
    args = parser.parse_args()

    st = SimulatorStore()
    if args.backend:
        st.backend_url = args.backend.rstrip("/")

    print(f"Création de {args.count} comptes sur {st.backend_url} avec l'email '{args.email}' (+XX) et le mot de passe '{args.password}'...")
    res = asyncio.run(seed_and_pair_test_users(st, count=args.count, common_password=args.password, login_prefix=args.prefix, base_email=args.email, real_names=args.real_names, human_login=args.human_login))
    print(res["message"])
    if res["errors"]:
        print("Erreurs rencontrées:", res["errors"])
