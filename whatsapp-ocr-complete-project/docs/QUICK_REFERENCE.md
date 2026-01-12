# Quick Reference: Redis Queue Deployment

## 🚀 Local Development (Docker Compose)

```bash
# 1. Setup environment
cp .env.redis.template .env
# Edit .env with your credentials

# 2. Start all services
docker-compose up -d

# 3. View logs
docker-compose logs -f webhook
docker-compose logs -f worker

# 4. Check health
curl http://localhost:8080/health
curl http://localhost:8080/metrics

# 5. Stop services
docker-compose down
```

## 🔧 Manual Development (No Docker)

```bash
# Terminal 1: Redis
redis-server

# Terminal 2: Webhook
source venv/bin/activate
pip install -r requirements-webhook.txt
python producer.py

# Terminal 3: Worker
source venv/bin/activate
pip install -r requirements-worker.txt
python worker.py start

# Terminal 4: Monitor
python worker.py stats
```

## ☁️ SAP BTP Cloud Foundry Deployment

```bash
# 1. Create Redis service
cf create-service redis small invoice-redis

# 2. Push webhook
cat > manifest-webhook.yml <<EOF
applications:
- name: invoice-webhook
  memory: 512M
  instances: 2
  command: gunicorn -w 4 -b 0.0.0.0:\$PORT producer:app
  services:
    - invoice-redis
EOF

cf push -f manifest-webhook.yml

# 3. Push worker
cat > manifest-worker.yml <<EOF
applications:
- name: invoice-worker
  memory: 1G
  instances: 3
  command: python worker.py start
  services:
    - invoice-redis
  health-check-type: process
EOF

cf push -f manifest-worker.yml

# 4. Set environment variables
cf set-env invoice-webhook WHATSAPP_API_TOKEN "your-token"
cf set-env invoice-worker WHATSAPP_API_TOKEN "your-token"

# 5. Restage
cf restage invoice-webhook
cf restage invoice-worker

# 6. Scale workers
cf scale invoice-worker -i 5

# 7. View logs
cf logs invoice-webhook --recent
cf logs invoice-worker --recent
```

## 🎯 Kubernetes (Kyma) Deployment

```bash
# 1. Build images
docker build -f Dockerfile.webhook -t your-registry/invoice-webhook:latest .
docker build -f Dockerfile.worker -t your-registry/invoice-worker:latest .
docker push your-registry/invoice-webhook:latest
docker push your-registry/invoice-worker:latest

# 2. Create secrets
kubectl create secret generic redis-creds \
  --from-literal=host=redis-service \
  --from-literal=port=6379 \
  --from-literal=password=your-password

kubectl create secret generic whatsapp-creds \
  --from-literal=api-token=your-token \
  --from-literal=phone-id=your-phone-id

# 3. Deploy webhook
kubectl apply -f k8s-webhook-deployment.yaml

# 4. Deploy worker
kubectl apply -f k8s-worker-deployment.yaml

# 5. Scale
kubectl scale deployment invoice-worker --replicas=5

# 6. Check status
kubectl get pods
kubectl logs -f deployment/invoice-webhook
kubectl logs -f deployment/invoice-worker
```

## 🔍 Monitoring Commands

```bash
# Queue statistics
python worker.py stats

# List workers
python worker.py workers

# Requeue failed jobs
python worker.py requeue-failed

# Empty queue (CAREFUL!)
python worker.py empty

# Check specific job
curl http://localhost:8080/job/{job_id}

# Redis CLI
redis-cli
> LLEN rq:queue:invoice-jobs
> SMEMBERS rq:workers
> KEYS processed:message:*
```

## 🐛 Troubleshooting Commands

```bash
# Check Redis connection
python redis_queue.py

# Check webhook health
curl http://localhost:8080/health

# View all logs
docker-compose logs -f

# Restart specific service
docker-compose restart worker

# Check Redis memory
redis-cli INFO memory

# Check queue depth
redis-cli LLEN rq:queue:invoice-jobs

# View failed jobs
redis-cli LLEN rq:queue:invoice-jobs:failed

# Monitor Redis in real-time
redis-cli MONITOR
```

## 📊 Scaling Commands

```bash
# Docker Compose - Scale workers
docker-compose up --scale worker=3

# Cloud Foundry - Scale
cf scale invoice-worker -i 5 -m 2G

# Kubernetes - Scale
kubectl scale deployment invoice-worker --replicas=10

# Kubernetes - Autoscale
kubectl autoscale deployment invoice-worker \
  --cpu-percent=70 \
  --min=2 \
  --max=10
```

## 🧪 Testing Commands

```bash
# Test Redis connection
python -c "from redis_queue import redis_manager; print(redis_manager.health_check())"

# Send test webhook
curl -X POST http://localhost:8080/webhook \
  -H "Content-Type: application/json" \
  -d @test-webhook-payload.json

# Check job status
curl http://localhost:8080/job/invoice:test_msg_123

# View metrics
curl http://localhost:8080/metrics | jq
```

## 🔒 Security Commands

```bash
# Generate secure verify token
python -c "import secrets; print(secrets.token_urlsafe(32))"

# Rotate Redis password
cf update-service invoice-redis -c '{"password":"new-password"}'

# Update secrets in Kubernetes
kubectl delete secret redis-creds
kubectl create secret generic redis-creds --from-literal=password=new-password

# Restart to apply
kubectl rollout restart deployment/invoice-webhook
kubectl rollout restart deployment/invoice-worker
```

## 🎨 Development Workflow

```bash
# 1. Start services
docker-compose up -d

# 2. Make code changes
vim jobs.py

# 3. Rebuild and restart
docker-compose build worker
docker-compose restart worker

# 4. Check logs
docker-compose logs -f worker

# 5. Test changes
curl -X POST http://localhost:8080/webhook -d @test-payload.json

# 6. Monitor queue
python worker.py stats
```

## 📦 Backup & Restore

```bash
# Backup Redis data
docker exec invoice-redis redis-cli BGSAVE
docker cp invoice-redis:/data/dump.rdb ./backup/

# Restore Redis data
docker cp ./backup/dump.rdb invoice-redis:/data/
docker-compose restart redis

# Export queue to file
redis-cli --rdb /backup/redis-backup.rdb

# Cloud Foundry backup
cf create-service-key invoice-redis backup-key
cf service-key invoice-redis backup-key
```

## 🔄 Maintenance Commands

```bash
# Clear old completed jobs
redis-cli DEL rq:finished

# Clear all processed message IDs
redis-cli --scan --pattern "processed:message:*" | xargs redis-cli DEL

# Check Redis memory usage
redis-cli INFO memory | grep used_memory_human

# Optimize Redis
redis-cli BGREWRITEAOF

# Check queue health
python worker.py stats

# Restart all services
docker-compose restart
```

## 📈 Performance Tuning

```bash
# Increase worker count
docker-compose up --scale worker=5

# Adjust job timeout (seconds)
export JOB_TIMEOUT=600

# Adjust retry settings
export JOB_MAX_RETRIES=5
export JOB_RETRY_DELAY=120

# Monitor processing time
docker-compose logs worker | grep "processing_time"

# Check Redis performance
redis-cli --latency

# View slow queries
redis-cli SLOWLOG GET 10
```

## 🆘 Emergency Commands

```bash
# Stop all processing immediately
docker-compose stop worker

# Clear entire queue (CAREFUL!)
python worker.py empty

# Requeue all failed jobs
python worker.py requeue-failed

# Flush Redis (NUCLEAR OPTION - DELETES EVERYTHING)
redis-cli FLUSHALL  # DON'T USE IN PRODUCTION

# Emergency restart
docker-compose down && docker-compose up -d

# Check if webhook responding
curl -v http://localhost:8080/health

# Force kill all workers
pkill -f "python worker.py"
```

---

## Environment Variables Reference

```bash
# Required
REDIS_HOST=localhost
REDIS_PORT=6379
WHATSAPP_API_TOKEN=your_token
WHATSAPP_PHONE_NUMBER_ID=your_phone_id
SAP_HANA_HOST=your_host
SAP_HANA_USER=your_user
SAP_HANA_PASSWORD=your_password

# Optional
REDIS_PASSWORD=
QUEUE_NAME=invoice-jobs
JOB_TIMEOUT=300
JOB_MAX_RETRIES=3
JOB_RETRY_DELAY=60
OCR_SERVICE_URL=http://localhost:8082
```

---

## Production Checklist

- [ ] Redis password set
- [ ] Environment variables configured
- [ ] Health checks working
- [ ] Logs being collected
- [ ] Monitoring dashboard setup
- [ ] Alerting configured
- [ ] Backup strategy implemented
- [ ] Scaling policy defined
- [ ] Error handling tested
- [ ] Load testing completed
- [ ] Documentation updated
- [ ] Team trained on troubleshooting

---

## Quick Links

- [Full Documentation](README_REDIS_QUEUE.md)
- [RQ Docs](https://python-rq.org/)
- [Redis Docs](https://redis.io/docs/)
- [WhatsApp API](https://developers.facebook.com/docs/whatsapp)
