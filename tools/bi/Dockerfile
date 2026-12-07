# the stock image has no IRIS driver. 0.18.1 on purpose: newer releases ignore the host name
# under the SQLAlchemy 1.4 that Superset ships
FROM apache/superset:6.1.0
USER root
RUN uv pip install --no-cache --python /app/.venv/bin/python sqlalchemy-iris==0.18.1 intersystems-irispython==5.3.2
COPY superset_config.py /app/pythonpath/superset_config.py
COPY start.sh import.py /app/monday/
USER superset
CMD ["sh", "/app/monday/start.sh"]
