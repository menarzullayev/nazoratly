"""PostgreSQL 18 reports a delete blocked by an ON DELETE RESTRICT foreign key as 23001 instead of 23503.

The API must answer the same 422 on every supported major, while a trigger's own restrict_violation stays a 409.
"""

from __future__ import annotations

from typing import Any

import psycopg
import pytest

from nazoratly.errors import Conflict, Unprocessable, translate_db_error

SETUP = """
CREATE TEMP TABLE fk_parent (id int PRIMARY KEY);
CREATE TEMP TABLE fk_restrict (pid int REFERENCES fk_parent (id) ON DELETE RESTRICT);
CREATE TEMP TABLE fk_plain (pid int REFERENCES fk_parent (id));
CREATE TEMP TABLE guarded (id int);
CREATE FUNCTION pg_temp.refuse() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'append only' USING ERRCODE = 'restrict_violation'; END $$;
CREATE TRIGGER guard BEFORE DELETE ON guarded FOR EACH ROW EXECUTE FUNCTION pg_temp.refuse();
INSERT INTO fk_parent VALUES (1), (2);
INSERT INTO fk_restrict VALUES (1);
INSERT INTO fk_plain VALUES (2);
INSERT INTO guarded VALUES (1);
"""


def failure(dsn: str, statement: str) -> psycopg.Error:
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute(SETUP)
        with pytest.raises(psycopg.Error) as caught:
            conn.execute(statement)
    return caught.value


def test_delete_blocked_by_a_restrict_foreign_key_is_a_422(super_dsn: str) -> None:
    error = translate_db_error(failure(super_dsn, "DELETE FROM fk_parent WHERE id = 1"))
    assert isinstance(error, Unprocessable), error
    assert error.details["constraint"] == "fk_restrict_pid_fkey"


def test_delete_blocked_by_a_plain_foreign_key_is_a_422(super_dsn: str) -> None:
    error = translate_db_error(failure(super_dsn, "DELETE FROM fk_parent WHERE id = 2"))
    assert isinstance(error, Unprocessable), error


def test_a_trigger_restrict_violation_stays_a_409(super_dsn: str) -> None:
    error: Any = translate_db_error(failure(super_dsn, "DELETE FROM guarded"))
    assert isinstance(error, Conflict) and not isinstance(error, Unprocessable), error
