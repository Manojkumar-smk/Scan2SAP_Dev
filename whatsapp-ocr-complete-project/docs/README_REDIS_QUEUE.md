# Redis Queue Architecture for Invoice Processing

## 📋 Table of Contents
- [Why Redis Queue?](#why-redis-queue)
- [Architecture Overview](#architecture-overview)
- [Project Structure](#project-structure)
- [Quick Start](#quick-start)
- [Deployment Guide](#deployment-guide)
- [Best Practices](#best-practices)
- [Monitoring](#monitoring)
- [Troubleshooting](#troubleshooting)

---

## Why Redis Queue?

### The Problem
**WhatsApp webhook timeout constraint:**
- WhatsApp expects webhook response within **2-3 seconds**
- Invoice processing takes **10-30 seconds**:
  - PDF download: 1-2s
  - OCR processing: 5-20s
  - SAP HANA query: 2-5s
  - WhatsApp reply: 1-2s

❌ **Without queue**: Webhook times out → WhatsApp retries → Duplicate processing

✅ **With Redis queue**: Fast ACK (< 200ms) → Async processing → No timeouts

### The Solution: Producer-Consumer Pattern

```
┌──────────────┐    ┌──────────────┐    ┌──────────────┐
│   WhatsApp   │ ──▶│   Webhook    │ ──▶│ Redis Queue  │
│              │ ◀──│  (Producer)  │    │              │
└──────────────┘    └──────────────┘    └──────────────┘
      │                    │                    │
      │                    │                    ▼
      │                    │            ┌──────────────┐
      │                    │            │   Worker     │
      │                    │            │ (Consumer)   │
      │                    │            └──────────────┘
      │                    │                    │
      │                    │                    ▼
      │                    │            ┌──────────────┐
      │                    │            │     OCR      │
      │                    │            │  + SAP HANA  │
      │                    │            └──────────────┘
      │                    │                    │
      │                    └────────────────────┘
      │                         (final reply)
      └────────────────────────────────────────┘
```

---

## Architecture Overview

### Components

#### 1. **Producer (Webhook Service)**
- **Purpose**: Receives WhatsApp webhooks
- **Response Time**: < 200ms
- **Actions**:
  1. Validates incoming message
  2. Sends immediate ACK to user
  3. Enqueues job to Redis
  4. Returns 200 OK to WhatsApp

#### 2. **Consumer (Worker Service)**
- **Purpose**: Processes jobs from queue
- **Processing Time**: 10-30s per job
- **Actions**:
  1. Dequeues job from Redis
  2. Downloads invoice PDF
  3. Calls OCR service
  4. Queries SAP HANA
  5. Sends final WhatsApp reply

#### 3. **Redis Queue**
- **Purpose**: Job queue and state management
- **Features**:
  - Job persistence
  - Retry mechanism
  - Failed job tracking
  - Idempotency management

### Key Features

#### ✅ Reliability
- **Retries**: Up to 3 retries with exponential backoff
- **Failed Queue**: Failed jobs moved to separate queue
- **Job Persistence**: Redis AOF/RDB for durability

#### ✅ Idempotency
- **Duplicate Prevention**: Uses Redis to track processed message IDs
- **TTL**: Processed IDs expire after 1 hour
- **Check**: Before enqueueing, verify message not already processed

#### ✅ Observability
- **Structured Logging**: JSON logs with context
- **Metrics**: Queue depth, processing time, success/failure rates
- **Health Checks**: Redis connectivity, queue status

---

## Project Structure

```
whatsapp-ocr-sap/
├── redis_queue.py              # Redis connection & queue management
├── jobs.py                     # Job definitions & processing logic
├── producer.py                 # Webhook service (Flask)
├── worker.py                   # RQ worker service
├── docker-compose.yml          # Docker setup for local dev
├── Dockerfile.webhook          # Webhook service Docker image
├── Dockerfile.worker           # Worker service Docker image
├── requirements-webhook.txt    # Producer dependencies
├── requirements-worker.txt     # Worker dependencies
├── .env.redis.template         # Environment variables template
└── README_REDIS_QUEUE.md       # This file
```

### File Descriptions

| File | Purpose | Key Functions |
|------|---------|---------------|
| `redis_queue.py` | Redis connection pool, queue wrapper, idempotency | `get_queue()`, `IdempotencyManager` |
| `jobs.py` | Invoice processing business logic | `process_invoice_job()` |
| `producer.py` | Flask webhook, job enqueueing | `/webhook`, `enqueue_invoice_job()` |
| `worker.py` | RQ worker, job execution | `InvoiceWorker.run()` |

---

## Quick Start

### Prerequisites
- Docker & Docker Compose
- Python 3.11+
- Redis 7+

### Local Development Setup

#### 1. **Clone & Configure**

```bash
# Create .env file
cp .env.redis.template .env

# Edit with your credentials
nano .env
```

#### 2. **Start Services with Docker Compose**

```bash
# Start all services (Redis, Webhook, Worker)
docker-compose up -d

# Check logs
docker-compose logs -f

# View specific service
docker-compose logs -f webhook
docker-compose logs -f worker
```

#### 3. **Verify Services**

```bash
# Check health
curl http://localhost:8080/health

# Check queue metrics
curl http://localhost:8080/metrics

# View Redis data (Redis Commander GUI)
docker-compose --profile dev up redis-commander
# Open: http://localhost:8081
```

#### 4. **Test with Sample Job**

```bash
# Check Redis connection
python redis_queue.py

# View queue stats
python worker.py stats

# List active workers
python worker.py workers
```

### Manual Setup (Without Docker)

#### 1. **Start Redis**

```bash
# Install Redis
brew install redis  # macOS
sudo apt-get install redis-server  # Ubuntu

# Start Redis
redis-server
```

#### 2. **Install Dependencies**

```bash
# Create virtual environment
python -m venv venv
source venv/bin/activate  # On Windows: venv\Scripts\activate

# Install webhook dependencies
pip install -r requirements-webhook.txt

# Install worker dependencies
pip install -r requirements-worker.txt
```

#### 3. **Start Services**

```bash
# Terminal 1: Start webhook service
python producer.py

# Terminal 2: Start worker
python worker.py start

# Terminal 3: Monitor queue
watch -n 2 'python worker.py stats'
```

---

## Deployment Guide

### Option 1: SAP BTP Cloud Foundry

#### 1. **Deploy Webhook Service**

```bash
# Create manifest-webhook.yml
cat > manifest-webhook.yml <<EOF
applications:
- name: invoice-webhook
  memory: 512M
  instances: 2
  buildpack: python_buildpack
  command: gunicorn -w 4 -b 0.0.0.0:\$PORT producer:app
  services:
    - invoice-redis
    - invoice-hana-db
  env:
    REDIS_HOST: ((redis-host))
    QUEUE_NAME: invoice-jobs
EOF

# Push to Cloud Foundry
cf push -f manifest-webhook.yml
```

#### 2. **Deploy Worker Service**

```bash
# Create manifest-worker.yml
cat > manifest-worker.yml <<EOF
applications:
- name: invoice-worker
  memory: 1G
  instances: 3
  buildpack: python_buildpack
  command: python worker.py start
  services:
    - invoice-redis
    - invoice-hana-db
  env:
    REDIS_HOST: ((redis-host))
    QUEUE_NAME: invoice-jobs
    JOB_MAX_RETRIES: 3
  health-check-type: process
EOF

# Push worker
cf push -f manifest-worker.yml
```

#### 3. **Create Redis Service**

```bash
# Use SAP BTP Redis service
cf create-service redis small invoice-redis

# Or use external managed Redis
# Redis Cloud, AWS ElastiCache, Azure Cache for Redis
```

#### 4. **Scale Workers**

```bash
# Scale based on load
cf scale invoice-worker -i 5

# Auto-scaling (if available)
cf create-autoscaling-rule invoice-worker cpu 70 80 1 10
```

### Option 2: Kubernetes (Kyma)

#### 1. **Create ConfigMap**

```bash
kubectl create configmap redis-config \
  --from-literal=QUEUE_NAME=invoice-jobs \
  --from-literal=JOB_MAX_RETRIES=3
```

#### 2. **Deploy Webhook**

```yaml
# webhook-deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: invoice-webhook
spec:
  replicas: 2
  selector:
    matchLabels:
      app: webhook
  template:
    metadata:
      labels:
        app: webhook
    spec:
      containers:
      - name: webhook
        image: your-registry/invoice-webhook:latest
        ports:
        - containerPort: 8080
        envFrom:
        - configMapRef:
            name: redis-config
        - secretRef:
            name: redis-credentials
```

#### 3. **Deploy Worker**

```yaml
# worker-deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: invoice-worker
spec:
  replicas: 3
  selector:
    matchLabels:
      app: worker
  template:
    metadata:
      labels:
        app: worker
    spec:
      containers:
      - name: worker
        image: your-registry/invoice-worker:latest
        envFrom:
        - configMapRef:
            name: redis-config
        - secretRef:
            name: redis-credentials
```

#### 4. **Apply**

```bash
kubectl apply -f webhook-deployment.yaml
kubectl apply -f worker-deployment.yaml
```

### Redis Hosting Options

| Option | Use Case | Cost | Setup |
|--------|----------|------|-------|
| **Local Docker** | Development | Free | `docker run redis:7-alpine` |
| **Cloud Foundry** | BTP Deployment | Low | `cf create-service redis` |
| **Redis Cloud** | Production | Medium | Managed service |
| **AWS ElastiCache** | AWS Infrastructure | Medium | Managed service |
| **Azure Cache** | Azure Infrastructure | Medium | Managed service |
| **Kyma Redis Chart** | Kubernetes | Low | Helm chart |

---

## Best Practices

### 1. **Why Use a Queue?**

**Problem without queue:**
```python
@app.route('/webhook', methods=['POST'])
def webhook():
    # ❌ BAD: This takes 30 seconds
    process_invoice()  # Timeout!
    return 'OK', 200
```

**Solution with queue:**
```python
@app.route('/webhook', methods=['POST'])
def webhook():
    # ✅ GOOD: This takes < 200ms
    queue.enqueue(process_invoice_job, data)
    return 'OK', 200
```

### 2. **Why Retries?**

**Transient failures:**
- Network timeout
- API rate limit
- Database connection issue

**Retry strategy:**
```python
# Exponential backoff
Retry 1: 60 seconds
Retry 2: 120 seconds  
Retry 3: 240 seconds
```

**When NOT to retry:**
- Invalid invoice format (permanent failure)
- Invoice not found in SAP (data issue)
- Authentication error (config issue)

### 3. **Why Idempotency?**

**Problem**: WhatsApp may send duplicate webhooks
**Solution**: Track processed message IDs in Redis

```python
# Before processing
if idempotency.is_processed(message_id):
    return "Already processed"

# After processing
idempotency.mark_processed(message_id, job_id)
```

**Benefits:**
- Prevents duplicate processing
- Avoids duplicate charges (OCR costs)
- Ensures data consistency

### 4. **Monitoring Best Practices**

**Track these metrics:**
```python
# Queue metrics
- Queued jobs count
- Average processing time
- Success rate
- Failure rate

# System metrics
- Worker count
- Memory usage
- Redis memory
- Queue depth over time
```

**Alerting thresholds:**
- Queue depth > 100: Scale workers
- Failure rate > 10%: Investigate
- Processing time > 60s: Optimize

---

## Monitoring

### Queue Statistics

```bash
# View current queue state
python worker.py stats

# Output:
╔══════════════════════════════════════════════════════════════╗
║                     QUEUE STATISTICS                        ║
╚══════════════════════════════════════════════════════════════╝

Queue: invoice-jobs
  Queued jobs: 5
  Started jobs: 2
  Finished jobs: 1234
  Failed jobs: 12
  Deferred jobs: 0
  Scheduled jobs: 0
  Workers: 3
```

### Worker Management

```bash
# List active workers
python worker.py workers

# Requeue failed jobs
python worker.py requeue-failed

# Empty queue (careful!)
python worker.py empty
```

### API Endpoints

```bash
# Health check
GET http://localhost:8080/health

# Queue metrics
GET http://localhost:8080/metrics

# Job status
GET http://localhost:8080/job/{job_id}
```

### Redis CLI Monitoring

```bash
# Connect to Redis
redis-cli

# Monitor commands
MONITOR

# Check queue length
LLEN rq:queue:invoice-jobs

# List all keys
KEYS *

# Check worker status
SMEMBERS rq:workers
```

---

## Troubleshooting

### Issue: Jobs not being processed

**Check:**
```bash
# Is worker running?
python worker.py workers

# Is Redis accessible?
redis-cli ping

# Are jobs in queue?
python worker.py stats
```

**Solution:**
```bash
# Start worker
python worker.py start

# Or restart with Docker
docker-compose restart worker
```

### Issue: High queue depth

**Symptoms:** Queued jobs > 100

**Solutions:**
```bash
# Scale workers
docker-compose up --scale worker=5

# Or in Cloud Foundry
cf scale invoice-worker -i 5
```

### Issue: Jobs failing repeatedly

**Check:**
```bash
# View failed jobs
python worker.py stats

# Check logs
docker-compose logs worker

# Investigate specific job
curl http://localhost:8080/job/{job_id}
```

**Solutions:**
```python
# Increase timeout
JOB_TIMEOUT=600  # 10 minutes

# Increase retries
JOB_MAX_RETRIES=5

# Fix root cause (check logs)
```

### Issue: Duplicate processing

**Check:**
```bash
# Is idempotency working?
redis-cli KEYS "processed:message:*"

# Check TTL
redis-cli TTL "processed:message:{message_id}"
```

**Solution:**
```python
# Increase TTL
JOB_RESULT_TTL=7200  # 2 hours
```

### Issue: Memory issues

**Check:**
```bash
# Redis memory usage
redis-cli INFO memory

# Queue sizes
redis-cli LLEN rq:queue:invoice-jobs
```

**Solutions:**
```bash
# Clear old finished jobs
redis-cli DEL rq:finished

# Reduce result TTL
JOB_RESULT_TTL=1800  # 30 minutes

# Scale Redis
# Use Redis Cloud or managed service
```

---

## Performance Tuning

### Worker Optimization

```bash
# More workers = higher throughput
docker-compose up --scale worker=5

# Tune worker settings
JOB_TIMEOUT=300      # Balance timeout vs queue depth
JOB_MAX_RETRIES=3    # Too many = wasted processing
```

### Redis Optimization

```bash
# In redis.conf
maxmemory 2gb
maxmemory-policy allkeys-lru

# Enable persistence
appendonly yes
appendfsync everysec
```

### Queue Management

```python
# Priority queues (if needed)
high_priority_queue = Queue('high-priority')
normal_queue = Queue('invoice-jobs')
low_priority_queue = Queue('low-priority')

# Worker listens to queues in order
worker = Worker([high_priority_queue, normal_queue, low_priority_queue])
```

---

## Security

### Redis Security

```bash
# Require password
REDIS_PASSWORD=strong_password_here

# Disable dangerous commands
rename-command FLUSHALL ""
rename-command FLUSHDB ""
rename-command CONFIG ""
```

### Network Security

```yaml
# Use private networking (Cloud Foundry)
applications:
- name: invoice-webhook
  routes:
    - route: invoice-webhook.cfapps.internal
```

### Secrets Management

```bash
# Use BTP credential store
cf create-service credstore standard invoice-creds

# Never commit secrets
echo ".env" >> .gitignore
```

---

## Scaling Guide

| Load | Workers | Redis | CF Instances |
|------|---------|-------|--------------|
| Light (< 100/day) | 1 | Small | 1 webhook, 1 worker |
| Medium (< 1000/day) | 3 | Medium | 2 webhook, 3 worker |
| Heavy (< 10000/day) | 10 | Large | 3 webhook, 10 worker |
| Enterprise | 20+ | Cluster | Auto-scale |

---

## Summary

✅ **Why Redis Queue?**
- Avoid WhatsApp webhook timeout
- Reliable async processing
- Scalable architecture

✅ **Key Features:**
- Automatic retries
- Idempotency
- Failed job recovery
- Easy monitoring

✅ **Best for:**
- Long-running tasks
- High reliability needs
- Scalable workloads

---

For more details, see:
- [RQ Documentation](https://python-rq.org/)
- [Redis Documentation](https://redis.io/documentation)
- [SAP BTP Documentation](https://help.sap.com/btp)
