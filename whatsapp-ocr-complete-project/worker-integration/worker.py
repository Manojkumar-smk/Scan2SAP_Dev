"""
RQ Worker Service
Consumes jobs from Redis queue and processes invoices
Runs as separate process/service from webhook
"""

import os
import sys
import logging
import signal
from rq import Worker, Queue, Connection
from rq.job import Job
from redis import Redis

from redis_queue import (
    redis_manager,
    get_queue,
    RedisConfig
)

# Configure logging with structured format
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - [%(levelname)s] - %(message)s',
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler('worker.log')
    ]
)
logger = logging.getLogger(__name__)

# Configuration
redis_config = RedisConfig()


class InvoiceWorker:
    """
    Custom RQ Worker wrapper for invoice processing
    Provides additional hooks and monitoring
    """
    
    def __init__(self, queue_names=None):
        """
        Initialize worker
        
        Args:
            queue_names: List of queue names to listen to
        """
        self.redis_conn = redis_manager.get_connection()
        
        if queue_names is None:
            queue_names = [redis_config.queue_name]
        
        self.queues = [Queue(name, connection=self.redis_conn) for name in queue_names]
        
        # Create RQ Worker
        self.worker = Worker(
            self.queues,
            connection=self.redis_conn,
            name=self._get_worker_name()
        )
        
        logger.info(f"Worker initialized: {self.worker.name}")
        logger.info(f"Listening to queues: {queue_names}")
    
    def _get_worker_name(self) -> str:
        """Generate unique worker name"""
        import socket
        hostname = socket.gethostname()
        pid = os.getpid()
        return f"invoice-worker-{hostname}-{pid}"
    
    def run(self):
        """
        Start worker main loop
        This blocks and processes jobs until interrupted
        """
        logger.info("="*70)
        logger.info("INVOICE WORKER STARTING")
        logger.info("="*70)
        logger.info(f"Worker: {self.worker.name}")
        logger.info(f"Queues: {[q.name for q in self.queues]}")
        logger.info(f"Redis: {redis_config.host}:{redis_config.port}")
        logger.info(f"Max retries: {redis_config.max_retries}")
        logger.info(f"Retry delay: {redis_config.retry_delay}s")
        logger.info("="*70)
        
        # Setup signal handlers for graceful shutdown
        signal.signal(signal.SIGTERM, self._handle_sigterm)
        signal.signal(signal.SIGINT, self._handle_sigint)
        
        try:
            # Start working
            logger.info("✓ Worker ready - waiting for jobs...")
            
            self.worker.work(
                burst=False,  # Run continuously
                logging_level='INFO',
                with_scheduler=True  # Enable scheduled jobs
            )
            
        except KeyboardInterrupt:
            logger.info("Worker interrupted by user")
            
        except Exception as e:
            logger.error(f"Worker error: {e}", exc_info=True)
            sys.exit(1)
        
        finally:
            self._cleanup()
    
    def _handle_sigterm(self, signum, frame):
        """Handle SIGTERM signal for graceful shutdown"""
        logger.info("Received SIGTERM - shutting down gracefully...")
        self.worker.request_stop()
    
    def _handle_sigint(self, signum, frame):
        """Handle SIGINT (Ctrl+C) for graceful shutdown"""
        logger.info("Received SIGINT - shutting down gracefully...")
        self.worker.request_stop()
    
    def _cleanup(self):
        """Cleanup resources on shutdown"""
        logger.info("Worker shutting down...")
        redis_manager.close()
        logger.info("✓ Cleanup complete")


# ============================================================================
# Worker Event Handlers (Hooks)
# ============================================================================

def on_job_started(job: Job):
    """
    Called when job starts processing
    
    Args:
        job: RQ Job instance
    """
    logger.info(f"[JOB START] {job.id} - {job.description}")
    logger.info(f"  Queue: {job.origin}")
    logger.info(f"  Timeout: {job.timeout}s")
    logger.info(f"  Retry: {job.retries_left} retries left")


def on_job_success(job: Job, connection: Redis, result):
    """
    Called when job completes successfully
    
    Args:
        job: RQ Job instance
        connection: Redis connection
        result: Job result
    """
    duration = (job.ended_at - job.started_at).total_seconds() if job.ended_at and job.started_at else 0
    
    logger.info(f"[JOB SUCCESS] {job.id}")
    logger.info(f"  Duration: {duration:.2f}s")
    logger.info(f"  Result: {result}")
    
    # Optional: Store metrics in Redis
    try:
        metrics_key = f"metrics:job:{job.id}"
        connection.hmset(metrics_key, {
            'status': 'success',
            'duration': duration,
            'ended_at': job.ended_at.isoformat() if job.ended_at else None
        })
        connection.expire(metrics_key, 86400)  # 24 hours
    except Exception as e:
        logger.warning(f"Failed to store metrics: {e}")


def on_job_failure(job: Job, connection: Redis, type, value, traceback):
    """
    Called when job fails
    
    Args:
        job: RQ Job instance
        connection: Redis connection
        type: Exception type
        value: Exception value
        traceback: Exception traceback
    """
    logger.error(f"[JOB FAILED] {job.id}")
    logger.error(f"  Error: {type.__name__}: {value}")
    logger.error(f"  Retries left: {job.retries_left}")
    
    # Move to failed queue if no retries left
    if job.retries_left == 0:
        logger.error(f"  No retries left - moving to failed queue")
        
        # Store failure info
        try:
            failed_key = f"failed:job:{job.id}"
            connection.hmset(failed_key, {
                'job_id': job.id,
                'error_type': type.__name__,
                'error_message': str(value),
                'traceback': traceback,
                'failed_at': job.ended_at.isoformat() if job.ended_at else None
            })
            connection.expire(failed_key, redis_config.failure_ttl)
        except Exception as e:
            logger.error(f"Failed to store failure info: {e}")


def on_job_stopped(job: Job, connection: Redis):
    """
    Called when job is stopped/cancelled
    
    Args:
        job: RQ Job instance
        connection: Redis connection
    """
    logger.warning(f"[JOB STOPPED] {job.id}")


# ============================================================================
# Worker Management Commands
# ============================================================================

def start_worker(queue_names=None):
    """
    Start a worker
    
    Args:
        queue_names: List of queue names (optional)
    """
    worker = InvoiceWorker(queue_names)
    worker.run()


def list_workers():
    """List all active workers"""
    from rq import Worker
    
    redis_conn = redis_manager.get_connection()
    workers = Worker.all(connection=redis_conn)
    
    if not workers:
        print("\nNo active workers found\n")
        return
    
    print("\n" + "="*70)
    print("ACTIVE WORKERS")
    print("="*70)
    
    for worker in workers:
        print(f"\nWorker: {worker.name}")
        print(f"  State: {worker.get_state()}")
        print(f"  Queues: {[q.name for q in worker.queues]}")
        print(f"  Birth: {worker.birth_date}")
        print(f"  Current job: {worker.get_current_job_id()}")
        print(f"  Successful: {worker.successful_job_count}")
        print(f"  Failed: {worker.failed_job_count}")
    
    print("="*70 + "\n")


def show_queue_stats():
    """Show statistics for all queues"""
    queue = get_queue()
    
    print("\n" + "="*70)
    print("QUEUE STATISTICS")
    print("="*70)
    print(f"\nQueue: {queue.name}")
    print(f"  Queued jobs: {len(queue)}")
    print(f"  Started jobs: {queue.started_job_registry.count}")
    print(f"  Finished jobs: {queue.finished_job_registry.count}")
    print(f"  Failed jobs: {queue.failed_job_registry.count}")
    print(f"  Deferred jobs: {queue.deferred_job_registry.count}")
    print(f"  Scheduled jobs: {queue.scheduled_job_registry.count}")
    print(f"  Workers: {len(queue.workers)}")
    print("="*70 + "\n")


def empty_queue(queue_name=None):
    """
    Empty a queue (remove all jobs)
    
    Args:
        queue_name: Queue name (optional)
    """
    if queue_name is None:
        queue_name = redis_config.queue_name
    
    queue = Queue(queue_name, connection=redis_manager.get_connection())
    count = len(queue)
    
    if count == 0:
        print(f"\nQueue '{queue_name}' is already empty\n")
        return
    
    print(f"\nEmptying queue '{queue_name}' ({count} jobs)...")
    queue.empty()
    print(f"✓ Queue emptied\n")


def requeue_failed_jobs():
    """Requeue all failed jobs"""
    from rq.registry import FailedJobRegistry
    
    redis_conn = redis_manager.get_connection()
    queue = get_queue()
    failed_registry = FailedJobRegistry(queue=queue)
    
    failed_job_ids = failed_registry.get_job_ids()
    
    if not failed_job_ids:
        print("\nNo failed jobs to requeue\n")
        return
    
    print(f"\nRequeuing {len(failed_job_ids)} failed jobs...")
    
    for job_id in failed_job_ids:
        try:
            job = Job.fetch(job_id, connection=redis_conn)
            queue.enqueue_job(job)
            failed_registry.remove(job)
            print(f"  ✓ Requeued: {job_id}")
        except Exception as e:
            print(f"  ✗ Failed to requeue {job_id}: {e}")
    
    print(f"✓ Requeue complete\n")


# ============================================================================
# CLI Interface
# ============================================================================

def print_usage():
    """Print usage information"""
    print("""
╔══════════════════════════════════════════════════════════════════╗
║                     INVOICE WORKER CLI                          ║
╚══════════════════════════════════════════════════════════════════╝

Usage: python worker.py [command]

Commands:
  start              Start worker (default)
  workers            List active workers
  stats              Show queue statistics
  empty              Empty the queue
  requeue-failed     Requeue all failed jobs
  help               Show this help message

Environment Variables:
  REDIS_HOST         Redis host (default: localhost)
  REDIS_PORT         Redis port (default: 6379)
  REDIS_PASSWORD     Redis password (optional)
  QUEUE_NAME         Queue name (default: invoice-jobs)
  JOB_TIMEOUT        Job timeout in seconds (default: 300)
  JOB_MAX_RETRIES    Max retries (default: 3)

Examples:
  python worker.py                # Start worker
  python worker.py stats          # Show statistics
  python worker.py workers        # List workers
  python worker.py requeue-failed # Retry failed jobs

For production deployment, use:
  rq worker invoice-jobs --with-scheduler
    """)


def main():
    """Main CLI entry point"""
    import sys
    
    command = sys.argv[1] if len(sys.argv) > 1 else 'start'
    
    if command in ['help', '--help', '-h']:
        print_usage()
        sys.exit(0)
    
    # Setup handlers for RQ worker
    from rq import Worker
    Worker._install_signal_handlers = lambda self: None  # Prevent double signal handling
    
    try:
        if command == 'start':
            start_worker()
        
        elif command == 'workers':
            list_workers()
        
        elif command == 'stats':
            show_queue_stats()
        
        elif command == 'empty':
            empty_queue()
        
        elif command == 'requeue-failed':
            requeue_failed_jobs()
        
        else:
            print(f"Unknown command: {command}\n")
            print_usage()
            sys.exit(1)
    
    except KeyboardInterrupt:
        print("\n\nInterrupted by user\n")
        sys.exit(0)
    
    except Exception as e:
        logger.error(f"Fatal error: {e}", exc_info=True)
        sys.exit(1)


if __name__ == '__main__':
    main()
