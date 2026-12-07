import os

# signs local session cookies only; set BI_SECRET_KEY for anything shared
SECRET_KEY = os.environ.get("BI_SECRET_KEY", "monday-rush-local-development-key-not-secret")

# plain http on localhost
TALISMAN_ENABLED = False

# numbers should follow SCO at once after a reload or a settings change
CACHE_CONFIG = {"CACHE_TYPE": "NullCache"}
DATA_CACHE_CONFIG = {"CACHE_TYPE": "NullCache"}

# Superset checks every query with sqlglot, which has no IRIS dialect and rejects SELECT TOP.
# T-SQL reads TOP; the only change is that names are quoted the way IRIS wants.
from sqlglot.dialects.tsql import TSQL


class IRIS(TSQL):
    class Tokenizer(TSQL.Tokenizer):
        IDENTIFIERS = ['"']


# Superset has no engine entry for IRIS and files it under "base"
SQLGLOT_DIALECTS_EXTENSIONS = {"base": IRIS, "iris": IRIS}

# sqlalchemy-iris 0.18.1 drops ORDER BY from any query with a row limit, so every table in the
# report would come out unsorted. IRIS accepts TOP together with ORDER BY.
from sqlalchemy_iris.base import IRISCompiler


def order_by_clause(self, select, **kw):
    text = self.process(select._order_by_clause, **kw)
    if not text or select._offset_clause is not None:
        return ""
    if self._get_limit_or_fetch(select) is None:
        return "" if self.is_subquery() else " ORDER BY " + text
    return " ORDER BY " + text if self._use_top(select) else ""


IRISCompiler.order_by_clause = order_by_clause
