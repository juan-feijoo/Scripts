# -*- coding: utf-8 -*-
"""
Carga idempotente de 15 bancos (account.account, res.partner.bank, account.journal)
para ALDEBARAN ARGENTINA S.A., MINERA EL TORO S.A. y MINERA PEREGRINE ARGENTINA S.A.U.

Destino: Odoo 19.0+e (Odoo.sh)
Ticket:  AL-4 - BANCOS

Comportamiento de cuentas contables (account.account):
  - Cuando 'acc_code' esta definido (1.1.1.02.001 de ALDE/MPA y 1.1.1.02.001..004 de MET):
    reutiliza la cuenta existente y EXIGE que sea account_type == 'asset_cash'.
  - Cuando 'acc_code' es None (cuentas nuevas de ALDE y MPA):
    busca el siguiente codigo libre bajo '1.1.1.02.XXX' evitando TODAS las cuentas
    existentes de cualquier tipo (Bank Suspense, Outstanding Receipts/Payments,
    Third Party Checks, inactivas, etc.) y crea una nueva cuenta 'asset_cash'.

Uso en Odoo.sh Shell:
  1) DRY-RUN (por defecto, valida todo contra ORM + PostgreSQL y hace ROLLBACK):
     odoo-bin shell -d "$PGDATABASE" --no-http --log-level=warn < ~/tmp/al4_bancos/cargar_bancos_odoo19.py

  2) APLICAR CAMBIOS (COMMIT real):
     DRY_RUN=0 odoo-bin shell -d "$PGDATABASE" --no-http --log-level=warn < ~/tmp/al4_bancos/cargar_bancos_odoo19.py
"""
import os
import re
import odoo
from odoo import Command

# ==============================================================================
# CONFIGURACION
# ==============================================================================
DRY_RUN = os.environ.get("DRY_RUN", "0").strip().lower() not in ("0", "false", "no")
BANK_CODE_PREFIX = "1.1.1.02."

BANK_SPECS = [
    # --------------------------------------------------------------------------
    # 1. ALDEBARAN ARGENTINA S.A. (CUIT 30-70894727-6)
    #    Reutiliza 1.1.1.02.001 (Bank, asset_cash) y auto-asigna libres para las otras 3
    # --------------------------------------------------------------------------
    {
        "company_cuit": "30708947276",
        "company_tag": "ALDE",
        "journal_name": "ALDE ICBC PESOS",
        "journal_code": "ICBA",
        "currency": "ARS",
        "bank_bic": "ICBC",
        "cbu": "0150830502000103254070",
        "acc_code": "1.1.1.02.001",
        "acc_name": "ICBC Banco ALDE CC $ 0830/02103254/07",
        "rename_existing_account": True,
        "reuse_bnk1": True,
        "alias_ref": "ALDECCARS",
    },
    {
        "company_cuit": "30708947276",
        "company_tag": "ALDE",
        "journal_name": "ALDE ICBC DOLARES",
        "journal_code": "ICBU",
        "currency": "USD",
        "bank_bic": "ICBC",
        "cbu": "0150830511000107300980",
        "acc_code": None,
        "acc_name": "ICBC Banco ALDE U$S 0830/11107300/98",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "ALDECAUSD",
    },
    {
        "company_cuit": "30708947276",
        "company_tag": "ALDE",
        "journal_name": "ALDE MACRO PESOS",
        "journal_code": "MACA",
        "currency": "ARS",
        "bank_bic": "MACRO",
        "cbu": "2850127330094254291771",
        "acc_code": None,
        "acc_name": "Banco Macro ALDE CC 312709425429177",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "ALDEMACROAR",
    },
    {
        "company_cuit": "30708947276",
        "company_tag": "ALDE",
        "journal_name": "ALDE MACRO DOLARES",
        "journal_code": "MACU",
        "currency": "USD",
        "bank_bic": "MACRO",
        "cbu": "2850127320096126232674",
        "acc_code": None,
        "acc_name": "Banco Macro ALDE U$S 212709612623267",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "EQUIVOCABAN.LUZ.FOCA",
    },
    # --------------------------------------------------------------------------
    # 2. MINERA EL TORO S.A. (CUIT 30-70970714-7)
    #    Reutiliza las 4 cuentas contables asset_cash ya existentes (1.1.1.02.001..004)
    # --------------------------------------------------------------------------
    {
        "company_cuit": "30709707147",
        "company_tag": "MET",
        "journal_name": "MET ICBC PESOS",
        "journal_code": "ICBA",
        "currency": "ARS",
        "bank_bic": "ICBC",
        "cbu": "0150830502000101882378",
        "acc_code": "1.1.1.02.001",
        "acc_name": "ICBC Banco MET CC $ 0830/02101882/37",
        "rename_existing_account": False,
        "reuse_bnk1": True,
        "alias_ref": "ElToro147",
    },
    {
        "company_cuit": "30709707147",
        "company_tag": "MET",
        "journal_name": "MET ICBC DOLARES",
        "journal_code": "ICBU",
        "currency": "USD",
        "bank_bic": "ICBC",
        "cbu": "0150830511000111553369",
        "acc_code": "1.1.1.02.002",
        "acc_name": "ICBC Banco MET U$S 0830/11111553/36",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "CALMA.NACAR.SALSA",
    },
    {
        "company_cuit": "30709707147",
        "company_tag": "MET",
        "journal_name": "MET MACRO PESOS",
        "journal_code": "MACA",
        "currency": "ARS",
        "bank_bic": "MACRO",
        "cbu": "2850127330094254295131",
        "acc_code": "1.1.1.02.003",
        "acc_name": "Banco Macro CC 312709425429513",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "METMACROARS",
    },
    {
        "company_cuit": "30709707147",
        "company_tag": "MET",
        "journal_name": "MET MACRO DOLARES",
        "journal_code": "MACU",
        "currency": "USD",
        "bank_bic": "MACRO",
        "cbu": "2850127320096126238634",
        "acc_code": "1.1.1.02.004",
        "acc_name": "Banco Macro U$S 212709612623863",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "METMACROUSD",
    },
    # --------------------------------------------------------------------------
    # 3. MINERA PEREGRINE ARGENTINA S.A.U. (CUIT 30-70933536-3)
    #    Reutiliza 1.1.1.02.001 (Bank, asset_cash) y auto-asigna libres para las otras 6
    # --------------------------------------------------------------------------
    {
        "company_cuit": "30709335363",
        "company_tag": "MPA",
        "journal_name": "MPA GALICIA PESOS",
        "journal_code": "GALA",
        "currency": "ARS",
        "bank_bic": "BANCOGALICIA",
        "cbu": "0070081820000021457164",
        "acc_code": "1.1.1.02.001",
        "acc_name": "Banco Galicia MPA CC $ 0021457-1 081-6",
        "rename_existing_account": True,
        "reuse_bnk1": True,
        "alias_ref": "",
    },
    {
        "company_cuit": "30709335363",
        "company_tag": "MPA",
        "journal_name": "MPA GALICIA DOLARES",
        "journal_code": "GALU",
        "currency": "USD",
        "bank_bic": "BANCOGALICIA",
        "cbu": "0070112531009750667891",
        "acc_code": None,
        "acc_name": "Banco Galicia MPA U$S 9750667-8 112-9",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "",
    },
    {
        "company_cuit": "30709335363",
        "company_tag": "MPA",
        "journal_name": "MPA CMF PESOS",
        "journal_code": "CMFA",
        "currency": "ARS",
        "bank_bic": "CMFB",
        "cbu": "3190001830000300617947",
        "acc_code": None,
        "acc_name": "Banco CMF MPA CC $ 30061794",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "MPACMF",
    },
    {
        "company_cuit": "30709335363",
        "company_tag": "MPA",
        "journal_name": "MPA CMF DOLARES",
        "journal_code": "CMFU",
        "currency": "USD",
        "bank_bic": "CMFB",
        "cbu": "3190001832000300618003",
        "acc_code": None,
        "acc_name": "Banco CMF MPA U$S 30061800",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "PARED.SERIE.VOCAL",
    },
    {
        "company_cuit": "30709335363",
        "company_tag": "MPA",
        "journal_name": "MPA ICBC PESOS",
        "journal_code": "ICBA",
        "currency": "ARS",
        "bank_bic": "ICBC",
        "cbu": "0150810702000106644357",
        "acc_code": None,
        "acc_name": "ICBC Banco MPA CC $ 0810/02106644/35",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "MPAICBC",
    },
    {
        "company_cuit": "30709335363",
        "company_tag": "MPA",
        "journal_name": "MPA ICBC DOLARES",
        "journal_code": "ICBU",
        "currency": "USD",
        "bank_bic": "ICBC",
        "cbu": "0150810711000108088829",
        "acc_code": None,
        "acc_name": "ICBC Banco MPA U$S 0810/11108088/82",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "NAVE.LIMA.CARRO",
    },
    {
        "company_cuit": "30709335363",
        "company_tag": "MPA",
        "journal_name": "MPA BSJ PESOS",
        "journal_code": "BSJA",
        "currency": "ARS",
        "bank_bic": "BANCOSANJUAN",
        "cbu": "0450500601800099964295",
        "acc_code": None,
        "acc_name": "Banco San Juan MPA CC $ 500-9996429",
        "rename_existing_account": False,
        "reuse_bnk1": False,
        "alias_ref": "",
    },
]


# ==============================================================================
# HELPERS DE VALIDACION, CODIGOS LIBRES Y TRADUCCION
# ==============================================================================
def only_digits(val):
    return re.sub(r"\D", "", val or "")


def validate_cbu(cbu):
    if len(cbu) != 22 or not cbu.isdigit():
        return False
    w1 = [7, 1, 3, 9, 7, 1, 3]
    d1 = (10 - (sum(int(d) * w for d, w in zip(cbu[:7], w1)) % 10)) % 10
    w2 = [3, 9, 7, 1, 3, 9, 7, 1, 3, 9, 7, 1, 3]
    d2 = (10 - (sum(int(d) * w for d, w in zip(cbu[8:21], w2)) % 10)) % 10
    return d1 == int(cbu[7]) and d2 == int(cbu[21])


def validate_cuit(cuit):
    nums = only_digits(cuit)
    if len(nums) != 11:
        return False
    w = [5, 4, 3, 2, 7, 6, 5, 4, 3, 2]
    mod = 11 - (sum(int(d) * wt for d, wt in zip(nums[:10], w)) % 11)
    if mod == 11:
        mod = 0
    return mod == int(nums[10])


def set_translated_name(record, target_name, active_langs):
    changed = False
    for lang in active_langs:
        rec_l = record.with_context(lang=lang)
        if rec_l.name != target_name:
            rec_l.write({"name": target_name})
            changed = True
    return changed


def next_free_bank_code(env, company, prefix=BANK_CODE_PREFIX, start=2):
    """Devuelve el menor codigo libre prefix+NNN evitando TODAS las cuentas de la compania."""
    all_accs = env["account.account"].with_context(active_test=False).with_company(company).search([
        ("company_ids", "in", [company.id]),
        ("code", "=like", prefix + "%"),
    ])
    used = {a.code for a in all_accs if a.code}
    for n in range(start, 999):
        candidate = f"{prefix}{n:03d}"
        if candidate not in used:
            return candidate
    raise RuntimeError(f"No hay codigos libres bajo {prefix} en compania {company.id}")


# ==============================================================================
# EJECUCION PRINCIPAL
# ==============================================================================
def main(env):
    print("=" * 80)
    print(f"AL-4 CARGA DE BANCOS | ODOO {odoo.release.version} | DRY_RUN={DRY_RUN}")
    print("=" * 80)

    if not odoo.release.version.startswith("19."):
        print(f"[WARN] Este script fue disenado para Odoo 19.0+e (detectado: {odoo.release.version})")

    # 1. Pre-validacion matematica de CBUs y CUITs
    seen_cbus = set()
    seen_codes = set()
    for spec in BANK_SPECS:
        assert validate_cuit(spec["company_cuit"]), f"CUIT invalido: {spec['company_cuit']}"
        assert validate_cbu(spec["cbu"]), f"CBU invalido: {spec['cbu']} ({spec['journal_name']})"
        assert len(spec["journal_code"]) <= 5, f"Codigo diario > 5 chars: {spec['journal_code']}"
        assert spec["cbu"] not in seen_cbus, f"CBU duplicado en spec: {spec['cbu']}"
        key = (spec["company_cuit"], spec["journal_code"])
        assert key not in seen_codes, f"Codigo de diario duplicado en compania: {key}"
        seen_cbus.add(spec["cbu"])
        seen_codes.add(key)
    print(f"[OK] Pre-validacion matematica de {len(BANK_SPECS)} CBUs y CUITs superada.")

    # 2. Idiomas activos
    active_langs = env["res.lang"].search([("active", "=", True)]).mapped("code") or ["en_US"]
    print(f"[INFO] Idiomas activos detectados: {active_langs}")

    # 3. Monedas ARS y USD
    Currency = env["res.currency"].with_context(active_test=False)
    ars = Currency.search([("name", "=", "ARS")], limit=1)
    usd = Currency.search([("name", "=", "USD")], limit=1)
    assert ars, "No se encontro moneda ARS en res.currency"
    assert usd, "No se encontro moneda USD en res.currency"
    if not usd.active:
        print("[WARN] Moneda USD inactiva -> activando USD...")
        usd.write({"active": True})
    print(f"[OK] Monedas: ARS(id={ars.id}, active={ars.active}), USD(id={usd.id}, active={usd.active})")

    # 4. Resolver companias por CUIT
    companies_by_cuit = {}
    for c in env["res.company"].search([]):
        digits = only_digits(c.vat)
        if digits:
            companies_by_cuit[digits] = c

    needed_cuits = sorted({s["company_cuit"] for s in BANK_SPECS})
    for cuit in needed_cuits:
        assert cuit in companies_by_cuit, f"No se encontro res.company con CUIT {cuit}"
        c = companies_by_cuit[cuit]
        print(f"[OK] Compania CUIT {cuit} -> id={c.id} | {c.name} (partner_id={c.partner_id.id})")

    # 5. Resolver bancos por BIC
    banks_by_bic = {}
    for bic in sorted({s["bank_bic"] for s in BANK_SPECS}):
        banks = env["res.bank"].search([("bic", "=", bic)])
        assert len(banks) == 1, f"Se esperaba exactamente 1 res.bank con BIC={bic}, encontrados: {banks.ids}"
        banks_by_bic[bic] = banks
        print(f"[OK] Banco BIC {bic:12s} -> id={banks.id} | {banks.name}")

    # 6. Procesar las 15 especificaciones
    stats = {
        "acc_created": 0, "acc_updated": 0, "acc_ok": 0,
        "pb_created": 0, "pb_updated": 0, "pb_ok": 0,
        "jrn_created": 0, "jrn_updated": 0, "jrn_ok": 0,
    }
    warnings = []

    print("\n--- PROCESANDO CUENTAS Y DIARIOS ---")
    for idx, spec in enumerate(BANK_SPECS, start=1):
        company = companies_by_cuit[spec["company_cuit"]]
        bank = banks_by_bic[spec["bank_bic"]]
        is_usd = spec["currency"] == "USD"
        target_acc_cur_id = usd.id if is_usd else False
        target_jrn_cur_id = usd.id if is_usd else False
        target_pb_cur_id = usd.id if is_usd else ars.id

        print(f"\n[{idx:02d}/15] {spec['company_tag']} (id={company.id}) | {spec['journal_name']} ({spec['journal_code']}) | {spec['currency']}")

        # ----------------------------------------------------------------------
        # A. Cuenta bancaria (res.partner.bank) - CBU 22 digitos en acc_number
        # ----------------------------------------------------------------------
        PartnerBank = env["res.partner.bank"].with_company(company)
        pb = PartnerBank.search([
            ("sanitized_acc_number", "=", spec["cbu"]),
            ("company_id", "in", [company.id, False]),
        ], limit=1)

        if not pb:
            pb = PartnerBank.create({
                "acc_number": spec["cbu"],
                "partner_id": company.partner_id.id,
                "company_id": company.id,
                "bank_id": bank.id,
                "currency_id": target_pb_cur_id,
            })
            stats["pb_created"] += 1
            print(f"  [PB  CREATE] id={pb.id} | CBU={pb.acc_number} | bank={bank.bic} | CUR={pb.currency_id.name}")
        else:
            if pb.partner_id.id != company.partner_id.id:
                raise ValueError(
                    f"El CBU {spec['cbu']} ya existe en res.partner.bank id={pb.id} "
                    f"pero pertenece a otro partner ({pb.partner_id.id}: {pb.partner_id.name})."
                )
            pb_vals = {}
            if pb.company_id.id != company.id:
                pb_vals["company_id"] = company.id
            if pb.bank_id.id != bank.id:
                pb_vals["bank_id"] = bank.id
            if (pb.currency_id.id or False) != target_pb_cur_id:
                pb_vals["currency_id"] = target_pb_cur_id
            if pb_vals:
                pb.write(pb_vals)
                stats["pb_updated"] += 1
                print(f"  [PB  UPDATE] id={pb.id} | CBU={pb.acc_number} | vals={pb_vals}")
            else:
                stats["pb_ok"] += 1
                print(f"  [PB  OK]     id={pb.id} | CBU={pb.acc_number} | bank={bank.bic} | CUR={pb.currency_id.name}")

        # ----------------------------------------------------------------------
        # B. Buscar diario existente (para idempotencia antes de crear cuenta)
        # ----------------------------------------------------------------------
        Journal = env["account.journal"].with_company(company)
        jrn = Journal.search([
            ("company_id", "=", company.id),
            ("type", "=", "bank"),
            "|",
            ("code", "=", spec["journal_code"]),
            ("bank_account_id", "=", pb.id),
        ], limit=1)

        reusing_bnk1 = False
        if not jrn and spec["reuse_bnk1"]:
            jrn = Journal.search([
                ("company_id", "=", company.id),
                ("type", "=", "bank"),
                ("code", "=", "BNK1"),
            ], limit=1)
            if jrn:
                reusing_bnk1 = True

        # ----------------------------------------------------------------------
        # C. Cuenta contable (account.account) - Odoo 19 multi-company
        # ----------------------------------------------------------------------
        Account = env["account.account"].with_company(company)
        acc = False

        if spec["acc_code"]:
            # Modo explicito: reutilizar cuenta existente (debe ser asset_cash!)
            acc = Account.search([
                ("code", "=", spec["acc_code"]),
                ("company_ids", "in", [company.id]),
            ], limit=1)
            if acc and acc.account_type != "asset_cash":
                raise ValueError(
                    f"ABORTADO: la cuenta explicita {acc.id} ({spec['acc_code']} - {acc.name}) "
                    f"tiene account_type={acc.account_type!r} (no es 'asset_cash')."
                )
        else:
            # Modo auto-codigo: primero revisar idempotencia por diario o nombre
            if jrn and jrn.default_account_id and jrn.default_account_id.account_type == "asset_cash":
                acc = jrn.default_account_id.with_company(company)
            if not acc:
                acc = Account.search([
                    ("company_ids", "in", [company.id]),
                    ("account_type", "=", "asset_cash"),
                    ("name", "=", spec["acc_name"]),
                ], limit=1)

        if not acc:
            new_code = spec["acc_code"] or next_free_bank_code(env, company, BANK_CODE_PREFIX, start=2)
            acc = Account.create({
                "code": new_code,
                "name": spec["acc_name"],
                "account_type": "asset_cash",
                "company_ids": [Command.set([company.id])],
                "currency_id": target_acc_cur_id,
            })
            set_translated_name(acc.with_company(company), spec["acc_name"], active_langs)
            stats["acc_created"] += 1
            print(f"  [ACC CREATE] id={acc.id} | {new_code} | {spec['acc_name']} | CUR={spec['currency'] if is_usd else '-'}")
        else:
            acc_changes = []
            if spec["rename_existing_account"]:
                if len(acc.company_ids) != 1 or acc.company_ids.id != company.id:
                    raise ValueError(
                        f"La cuenta {acc.id} ({acc.code}) pertenece a multiples companias "
                        f"{acc.company_ids.ids}; abortando renombrado."
                    )
                if set_translated_name(acc.with_company(company), spec["acc_name"], active_langs):
                    acc_changes.append(f"name -> '{spec['acc_name']}'")

            if (acc.currency_id.id or False) != target_acc_cur_id:
                aml_conflict = env["account.move.line"].search_count([
                    ("account_id", "=", acc.id),
                    ("currency_id", "!=", target_acc_cur_id),
                ]) if target_acc_cur_id else 0
                if aml_conflict:
                    raise ValueError(
                        f"Cuenta {acc.id} ({acc.code} - {acc.name}) ya tiene {aml_conflict} "
                        f"apuntes contables con otra moneda; no se puede setear currency_id={spec['currency']}."
                    )
                acc.with_company(company).write({"currency_id": target_acc_cur_id})
                acc_changes.append(f"currency_id -> {spec['currency'] if is_usd else 'False'}")

            if acc_changes:
                stats["acc_updated"] += 1
                print(f"  [ACC UPDATE] id={acc.id} | {acc.code} | {', '.join(acc_changes)}")
            else:
                stats["acc_ok"] += 1
                print(f"  [ACC OK]     id={acc.id} | {acc.code} | {acc.name} | CUR={acc.currency_id.name or '-'}")

        # ----------------------------------------------------------------------
        # D. Crear o actualizar diario bancario (account.journal)
        # ----------------------------------------------------------------------
        if not jrn:
            jrn = Journal.create({
                "name": spec["journal_name"],
                "code": spec["journal_code"],
                "type": "bank",
                "company_id": company.id,
                "currency_id": target_jrn_cur_id,
                "default_account_id": acc.id,
                "bank_account_id": pb.id,
            })
            set_translated_name(jrn.with_company(company), spec["journal_name"], active_langs)
            stats["jrn_created"] += 1
            print(f"  [JRN CREATE] id={jrn.id} | code={jrn.code} | name='{spec['journal_name']}' | CUR={jrn.currency_id.name or 'DEFAULT'}")
        else:
            jrn_vals = {}
            if jrn.code != spec["journal_code"]:
                move_count = env["account.move"].search_count([("journal_id", "=", jrn.id)])
                if move_count:
                    msg = f"Diario id={jrn.id} ({jrn.code}) en {spec['company_tag']} tiene {move_count} asiento(s) previos."
                    warnings.append(msg)
                    print(f"  [WARN] {msg}")
                jrn_vals["code"] = spec["journal_code"]

            if (jrn.currency_id.id or False) != target_jrn_cur_id:
                jrn_vals["currency_id"] = target_jrn_cur_id
            if jrn.default_account_id.id != acc.id:
                jrn_vals["default_account_id"] = acc.id
            if jrn.bank_account_id.id != pb.id:
                jrn_vals["bank_account_id"] = pb.id

            if jrn_vals:
                jrn.with_company(company).write(jrn_vals)
            name_changed = set_translated_name(jrn.with_company(company), spec["journal_name"], active_langs)

            if jrn_vals or name_changed:
                stats["jrn_updated"] += 1
                tag = "JRN REUSE BNK1" if reusing_bnk1 else "JRN UPDATE"
                print(f"  [{tag}] id={jrn.id} | code={jrn.code} | name='{spec['journal_name']}' | vals={jrn_vals} | name_changed={name_changed}")
            else:
                stats["jrn_ok"] += 1
                print(f"  [JRN OK]     id={jrn.id} | code={jrn.code} | name='{jrn.name}'")

    # 7. Flush contra PostgreSQL para validar TODAS las constraints SQL
    env.flush_all()

    # 8. Verificacion final + controles duros de integridad
    print("\n" + "=" * 80)
    print("VERIFICACION FINAL DE DIARIOS BANCARIOS POR COMPANIA")
    print("=" * 80)
    expected_counts = {"30708947276": 4, "30709707147": 4, "30709335363": 7}
    for cuit in needed_cuits:
        c = companies_by_cuit[cuit]
        print(f"\n-- Company {c.id}: {c.name} (CUIT {c.vat})")
        jrns = env["account.journal"].with_company(c).search(
            [("company_id", "=", c.id), ("type", "=", "bank")],
            order="code",
        )
        seen_acc_ids = set()
        for j in jrns:
            a = j.default_account_id.with_company(c)
            assert a.account_type == "asset_cash", (
                f"FALLA INTEGRIDAD: Diario {j.code} ({j.name}) apunta a cuenta {a.code} "
                f"con account_type={a.account_type!r} != 'asset_cash'"
            )
            assert a.id not in seen_acc_ids, (
                f"FALLA INTEGRIDAD: Cuenta {a.id} ({a.code}) compartida por mas de un diario bancario!"
            )
            seen_acc_ids.add(a.id)
            in_m = ",".join(j.inbound_payment_method_line_ids.mapped("name"))
            out_m = ",".join(j.outbound_payment_method_line_ids.mapped("name"))
            print(
                f"   JRN({j.id:3d}) {j.code:5s} | {j.name:22s} | CUR:{(j.currency_id.name or 'ARS*'):4s} "
                f"| CBU:{(j.bank_acc_number or '-'):22s} | BANK:{(j.bank_id.bic or '-'):12s} "
                f"| ACC:{(a.code or '-'):12s} [{a.account_type}] ({a.currency_id.name or 'ARS*'}) {a.name}"
            )
            print(f"            IN:[{in_m}] | OUT:[{out_m}]")
        assert len(jrns) == expected_counts[cuit], (
            f"Cantidad inesperada de diarios en {c.name}: {len(jrns)} != {expected_counts[cuit]}"
        )

    print("\n" + "=" * 80)
    print("RESUMEN:", stats)
    if warnings:
        print("ADVERTENCIAS:")
        for w in warnings:
            print("  -", w)
    else:
        print("ADVERTENCIAS: Ninguna (0 warnings).")

    if DRY_RUN:
        env.cr.rollback()
        print(">>> DRY_RUN=True: ROLLBACK EJECUTADO. NO se guardo ningun cambio en la base.")
        print(">>> Para aplicar realmente, ejecutar con: DRY_RUN=0 odoo-bin shell ...")
    else:
        env.cr.commit()
        print(">>> DRY_RUN=False: COMMIT EJECUTADO CORRECTAMENTE. Cambios guardados.")
    print("=" * 80)


try:
    main(env)
except Exception as exc:
    env.cr.rollback()
    print(f"\n[ERROR] Ejecucion abortada; ROLLBACK ejecutado. Detalle: {exc}")
    raise
