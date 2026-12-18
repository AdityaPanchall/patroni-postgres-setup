FROM postgres:16

USER root

RUN apt-get update && \
    apt-get install -y python3 python3-venv && \
    python3 -m venv /opt/patroni && \
    /opt/patroni/bin/pip install --no-cache-dir "patroni[etcd3]" psycopg2-binary && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

USER postgres

ENTRYPOINT ["/opt/patroni/bin/patroni"]
CMD ["/etc/patroni.yml"]
