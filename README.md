# PostgreSQL High Availability Cluster using Patroni and etcd

## 1. Project Overview

This project implements a **3-node PostgreSQL High Availability (HA) cluster using Patroni and etcd**, deployed using Docker Compose.

The objective is to configure PostgreSQL streaming replication, establish automatic Leader election, and test automatic failover when the current Leader becomes unavailable.

Patroni manages PostgreSQL high availability, while etcd acts as the Distributed Configuration Store (DCS) used for cluster coordination and Leader election.

### Technologies Used

| Technology | Version / Details | Purpose |
|---|---|---|
| Docker | 29.8.1 | Containerization |
| Docker Compose | v5.5.1 | Container orchestration |
| PostgreSQL | 16 | Relational database |
| Patroni | Installed using `patroni[etcd3]` | PostgreSQL HA management |
| etcd | 3.5.18 | Distributed Configuration Store |
| Python | Python 3 | Patroni runtime |
| Linux | AlmaLinux 9.8 | Host operating system |

---

## 2. Architecture

The project consists of six Docker containers:

- Three PostgreSQL containers.
- Three etcd containers.
- Each PostgreSQL container runs one Patroni process alongside its PostgreSQL server.

### Cluster Architecture

```text
                 PostgreSQL HA Cluster
                  Scope: postgres-ha

          +-------------------------------+
          |          etcd Cluster         |
          |                               |
          |   etcd1    etcd2    etcd3     |
          |                               |
          |       Distributed             |
          |    Configuration Store        |
          +---------------+---------------+
                          |
              Leader Election / DCS
                          |
          +---------------+---------------+
          |                               |
          |      PostgreSQL Cluster       |
          |                               |
          |  +---------+  +---------+     |
          |  |  pg1    |  |  pg2    |     |
          |  | Patroni |  | Patroni |     |
          |  |   PG16  |  |   PG16  |     |
          |  | Replica |  | Leader  |     |
          |  +---------+  +---------+     |
          |                               |
          |          +---------+          |
          |          |  pg3    |          |
          |          | Patroni |          |
          |          |   PG16  |          |
          |          | Replica |          |
          |          +---------+          |
          +-------------------------------+
```

**Important:** Patroni does not perform SQL replication itself. PostgreSQL handles streaming replication using WAL (Write-Ahead Logging). Patroni manages node roles, health checks, Leader election, failover, and PostgreSQL lifecycle.

### Container Details

| Container | Component | Port |
|---|---|---|
| etcd1 | etcd | 2379 |
| etcd2 | etcd | 2379 |
| etcd3 | etcd | 2379 |
| pg1 | PostgreSQL + Patroni | 5438 (host) |
| pg2 | PostgreSQL + Patroni | 5439 (host) |
| pg3 | PostgreSQL + Patroni | 5440 (host) |

PostgreSQL listens on port 5432 inside each database container. Patroni REST API uses port 8008 inside the containers.

### Docker Network

A shared Docker network named `patroni-net` is used for communication between PostgreSQL and etcd containers.

---

## 3. Project Directory Structure

The project directory is:

```text
patroni-ha-lab/
│
├── Dockerfile
│
├── docker-compose.yml
│
├── docker-compose-pg.yml
│
├── patroni.yml
│
└── .env
```

### Responsibilities of Each File

| File | Responsibility |
|---|---|
| `Dockerfile` | Builds the custom PostgreSQL + Patroni image |
| `docker-compose.yml` | Defines the three etcd containers |
| `docker-compose-pg.yml` | Defines the three PostgreSQL + Patroni containers |
| `patroni.yml` | Defines Patroni HA and PostgreSQL configuration |
| `.env` | Stores environment variables and sensitive credentials |

---

## 4. Custom Docker Image Creation

The official PostgreSQL 16 image does not include Patroni by default.

Therefore, a custom Docker image was created using `postgres:16` as the base image.

### Dockerfile

```dockerfile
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
```

### Explanation

- `FROM postgres:16`: Uses the official PostgreSQL 16 image.
- `USER root`: Allows installation of system dependencies.
- `apt-get install`: Installs Python and Python virtual environment support.
- `python3 -m venv`: Creates an isolated Python environment.
- `patroni[etcd3]`: Installs Patroni with etcd v3 client dependencies.
- `psycopg2-binary`: Installs the Python PostgreSQL adapter.
- `USER postgres`: Switches back to the non-root PostgreSQL user.
- `ENTRYPOINT`: Starts Patroni when the container launches.
- `CMD`: Supplies the Patroni configuration file path.

The resulting image is:

```text
patroni-postgres:16
```

### Build the Custom Image

```bash
docker build -t patroni-postgres:16 .
```

Verify:

```bash
docker images | grep patroni
```

Check the installed versions:

```bash
docker exec pg1 /opt/patroni/bin/patroni --version

docker exec pg1 postgres --version
```

---

## 5. etcd Cluster Deployment

Three etcd containers were deployed to provide distributed coordination.

The etcd image used:

```text
quay.io/coreos/etcd:v3.5.18
```

The file `docker-compose.yml` defines:

- etcd1
- etcd2
- etcd3

Each etcd node participates in the distributed etcd cluster.

### Start etcd

From the project directory:

```bash
docker compose up -d
```

### Verify Containers

```bash
docker ps
```

### Verify etcd Health

The etcd health endpoint can be checked from inside the respective containers.

Example:

```bash
docker exec etcd1 etcdctl endpoint health
```

Repeat for the remaining etcd nodes.

**Expected result:** All three etcd endpoints should report healthy.

A three-member etcd cluster requires at least two healthy members to maintain quorum.

---

## 6. Patroni Configuration

The file `patroni.yml` defines the configuration used by Patroni instances.

Important configuration areas include:

### Cluster Identity

```yaml
scope: postgres-ha
namespace: /service/
name: placeholder
```

- `scope`: Identifies the Patroni cluster.
- `namespace`: Defines the DCS key namespace.
- `name`: Node identity, replaced with the appropriate identity for each container.

### REST API

```yaml
restapi:
  listen: 0.0.0.0:8008
  connect_address: placeholder:8008
```

The REST API allows Patroni instances and administrative tools to communicate with Patroni.

### etcd Configuration

```yaml
etcd3:
  hosts:
    - etcd1:2379
    - etcd2:2379
    - etcd3:2379
```

Patroni communicates with the etcd cluster through these endpoints.

### Distributed Configuration Settings

```yaml
bootstrap:
  dcs:
    ttl: 30
    loop_wait: 10
    retry_timeout: 10
    maximum_lag_on_failover: 1048576
```

| Parameter | Purpose |
|---|---|
| `ttl` | Leader lock validity period in seconds |
| `loop_wait` | Interval between Patroni HA checks |
| `retry_timeout` | Time allocated for retry operations |
| `maximum_lag_on_failover` | Maximum permitted replica lag in bytes for failover eligibility |

### PostgreSQL Replication Parameters

```yaml
postgresql:
  parameters:
    wal_level: replica
    hot_standby: "on"
    max_wal_senders: 10
    max_replication_slots: 10
    wal_log_hints: "on"
```

These parameters enable PostgreSQL streaming replication and support replica management.

Other important configuration options include:

- `use_pg_rewind: true`
- `use_slots: true`
- PostgreSQL authentication
- PostgreSQL data directory
- Replication user
- `pg_hba` connection rules

**Note:** The `bootstrap.dcs` section is used during initial cluster initialization. Patroni stores these dynamic configuration values in etcd. Editing the bootstrap section after initialization does not automatically update the existing DCS configuration.

---

## 7. PostgreSQL Cluster Deployment

The file `docker-compose-pg.yml` defines the three PostgreSQL + Patroni containers.

All three containers use the custom image:

```text
patroni-postgres:16
```

The containers have:

| Container | Host Port | Internal PostgreSQL Port |
|---|---:|---:|
| pg1 | 5438 | 5432 |
| pg2 | 5439 | 5432 |
| pg3 | 5440 | 5432 |

Each container has its own persistent PostgreSQL data volume.

The Patroni configuration is mounted inside the containers at:

```text
/etc/patroni.yml
```

### Start PostgreSQL + Patroni Containers

```bash
docker compose -f docker-compose-pg.yml up -d
```

### Verify Running Containers

```bash
docker ps
```

### Verify Patroni Cluster

```bash
docker exec pg1 /opt/patroni/bin/patronictl \
-c /etc/patroni.yml list
```

The cluster should show one Leader and two Replicas.

---

## 8. PostgreSQL Cluster Verification

### Check Cluster Members

```bash
docker exec pg1 /opt/patroni/bin/patronictl \
-c /etc/patroni.yml list
```

The output displays:

- Cluster name
- Member names
- Hostnames
- Roles
- Node states
- Timeline
- Receive and replay LSN
- Replication lag

### Check PostgreSQL Recovery Status

On the Leader:

```bash
docker exec pg2 psql -U postgres -c \
"SELECT pg_is_in_recovery();"
```

Expected:

```text
f
```

`false` means the node is not in recovery and is operating as the primary.

On a Replica:

```bash
docker exec pg1 psql -U postgres -c \
"SELECT pg_is_in_recovery();"
```

Expected:

```text
t
```

`true` means the node is in recovery and operating as a standby.

### Check Streaming Replication

Run on the current Leader:

```bash
docker exec pg2 psql -U postgres -c \
"SELECT application_name, state, sync_state,
sent_lsn, replay_lsn
FROM pg_stat_replication;"
```

Expected:

- Both Replicas should appear.
- Replication state should be `streaming`.
- The replication mode in our setup is asynchronous.

---

## 9. Database and Table Creation

After the cluster was operational, the database `companydb` was created on the Leader.

Connect to PostgreSQL:

```bash
docker exec -it pg2 psql -U postgres
```

Create the database:

```sql
CREATE DATABASE companydb;
```

Connect:

```sql
\c companydb
```

### Create Departments Table

```sql
CREATE TABLE departments (
    dept_id INT PRIMARY KEY,
    dept_name VARCHAR(50) UNIQUE NOT NULL
);
```

### Create Employees Table

```sql
CREATE TABLE employees (
    emp_id INT PRIMARY KEY,
    emp_name VARCHAR(100) NOT NULL,
    email VARCHAR(100) UNIQUE,
    salary NUMERIC(10,2) CHECK (salary > 0),
    dept_id INT REFERENCES departments(dept_id)
);
```

The employees table contains a Foreign Key relationship with the departments table.

### Insert Department Records

```sql
INSERT INTO departments VALUES
(1, 'DevOps'),
(2, 'Database'),
(3, 'Networking');
```

### Insert Employee Records

```sql
INSERT INTO employees VALUES
(101, 'Rahul', 'rahul@example.com', 45000, 1),
(102, 'Amit', 'amit@example.com', 55000, 2),
(103, 'Neha', 'neha@example.com', 50000, 1),
(104, 'Priya', 'priya@example.com', 60000, 3);
```

### Verify Data

```sql
SELECT * FROM departments;

SELECT * FROM employees;
```

---

## 10. SQL Operations and Replication Verification

The following SQL operations were performed on the Leader:

- INSERT
- SELECT
- UPDATE
- DELETE
- DROP

Primary Key, Unique, NOT NULL, CHECK, and Foreign Key constraints were also implemented.

For example:

```sql
UPDATE employees
SET salary = 50000
WHERE emp_id = 101;
```

The database changes were verified on the Replicas to confirm that PostgreSQL streaming replication was functioning.

---

## 11. Automatic Failover Testing

Automatic failover was the main HA testing objective.

The purpose was to verify that Patroni could detect an unavailable Leader and promote an eligible Replica automatically.

### Initial Cluster State

Before testing:

| Node | Role | State |
|---|---|---|
| pg1 | Replica | streaming |
| pg2 | Replica | streaming |
| pg3 | Leader | running |

All Replicas were synchronized with zero reported lag.

### Step 1: Simulate Leader Failure

The current Leader was pg3.

To simulate an unexpected Leader failure:

```bash
docker stop pg3
```

This stopped the PostgreSQL + Patroni container running on pg3.

The etcd cluster was kept running so that quorum remained available.

### Step 2: Verify Automatic Promotion

Run:

```bash
docker exec pg1 /opt/patroni/bin/patronictl \
-c /etc/patroni.yml list
```

Observed result:

| Node | Role | State | Timeline |
|---|---|---|---|
| pg1 | Replica | streaming | 3 |
| pg2 | Leader | running | 3 |
| pg3 | Replica | stopped | - |

**Result:** Patroni successfully detected the Leader failure and promoted pg2.

The timeline changed from 2 to 3 after promotion.

### Step 3: Verify New Leader

```bash
docker exec pg2 psql -U postgres -c \
"SELECT pg_is_in_recovery();"
```

Observed result:

```text
f
```

This confirmed that pg2 was operating as the new primary.

### Step 4: Verify Database Availability

```bash
docker exec pg2 psql -U postgres -d companydb -c \
"SELECT * FROM employees;"
```

All four existing employee records were accessible after failover.

### Step 5: Perform Write Operation on New Leader

A new employee record was inserted on pg2:

```sql
INSERT INTO employees
(emp_id, emp_name, email, salary, dept_id)
VALUES
(105, 'FailoverUser', 'failover@example.com', 65000, 2);
```

The INSERT operation completed successfully.

### Step 6: Verify Replication on Remaining Replica

```bash
docker exec pg1 psql -U postgres -d companydb -c \
"SELECT * FROM employees WHERE emp_id = 105;"
```

**Result:** Employee 105 was successfully visible on pg1.

This confirmed that the new Leader was accepting writes and the surviving Replica was receiving replicated data.

### Step 7: Restart the Old Leader

The old Leader pg3 was started again:

```bash
docker start pg3
```

After allowing time for recovery and rejoining, the cluster was checked:

```bash
docker exec pg2 /opt/patroni/bin/patronictl \
-c /etc/patroni.yml list
```

Observed final state:

| Node | Role | State | Timeline |
|---|---|---|---|
| pg1 | Replica | streaming | 3 |
| pg2 | Leader | running | 3 |
| pg3 | Replica | streaming | 3 |

Both Replicas showed zero replication lag.

**Result:** The old Leader successfully rejoined the cluster as a Replica.

---

## 12. Final Failover Test Results

| Test | Result |
|---|---|
| Initial cluster health | Successful |
| Leader failure simulation | Successful |
| Automatic Leader promotion | Successful |
| New Leader verification | Successful |
| Database availability after failover | Successful |
| INSERT on new Leader | Successful |
| Replication to remaining Replica | Successful |
| Old Leader restart | Successful |
| Old Leader rejoining as Replica | Successful |
| Final three-node cluster health | Successful |

### Final Cluster Architecture

```text
                  postgres-ha
                       |
             +---------+---------+
             |         |         |
            pg1       pg2       pg3
             |         |         |
           Replica   Leader    Replica
             |         |         |
             +---------+---------+
                       |
              Streaming Replication
```

The final cluster has:

- One active Leader.
- Two streaming Replicas.
- All three nodes on Timeline 3.
- Zero reported replication lag.

**Automatic failover testing was successfully completed.**

---

## 13. Important Technical Learnings

During this implementation, the following concepts were explored:

1. PostgreSQL primary and standby architecture.
2. Patroni architecture and responsibilities.
3. Distributed Configuration Store (DCS).
4. etcd cluster and quorum.
5. PostgreSQL streaming replication.
6. WAL (Write-Ahead Logging).
7. Patroni Leader election.
8. Automatic failover.
9. PostgreSQL recovery mode.
10. PostgreSQL timelines.
11. Replica promotion and recovery.
12. Persistent Docker volumes.
13. Docker networking.
14. Patroni cluster monitoring using `patronictl`.

---

## 14. Important Notes

- Patroni manages PostgreSQL HA; PostgreSQL performs SQL execution and WAL-based replication.
- etcd provides distributed coordination and Leader lock management.
- PostgreSQL streaming replication in this setup is asynchronous.
- Automatic failover does not guarantee zero data loss under every failure condition.
- Replication is not a replacement for database backups.
- The broad `pg_hba` rules configured in this lab should be hardened before production use.
- Credentials and secrets must not be committed to GitHub.

### Security

The `.env` file contains sensitive configuration values.

Add it to `.gitignore`:

```gitignore
.env
```

Never upload database passwords or other secrets to a public repository.

---

## 15. Conclusion

A three-node PostgreSQL High Availability cluster was successfully implemented using Patroni and etcd with Docker Compose.

A custom Docker image was built using PostgreSQL 16 as the base image, with Patroni and its required dependencies installed.

The cluster was configured with three PostgreSQL nodes and three etcd nodes. PostgreSQL streaming replication was verified, and automatic failover was tested by stopping the active Leader.

Patroni successfully promoted a Replica, database operations continued on the new Leader, and the old Leader successfully rejoined the cluster as a Replica.

**Final outcome: A functioning three-node PostgreSQL HA cluster with successfully tested automatic failover.**

