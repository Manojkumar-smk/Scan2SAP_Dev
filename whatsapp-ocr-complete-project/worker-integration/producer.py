"""
WhatsApp Webhook Producer Service
Receives WhatsApp webhook events and enqueues jobs to Redis
Fast response (< 2 seconds) to avoid timeout
"""

from flask import Flask, request, jsonify
import logging
import os
from datetime import datetime
from rq import Retry
from rq.job import Job
import json

from redis_queue import (
    get_queue,
    get_idempotency_manager,
    redis_manager,
    RedisConfig
)
from jobs import process_invoice_job

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

# Initialize Flask app
app = Flask(__name__)

# Configuration
WHATSAPP_VERIFY_TOKEN = os.getenv('WHATSAPP_VERIFY_TOKEN', 'default-verify-token')
WHATSAPP_API_TOKEN = os.getenv('WHATSAPP_API_TOKEN')
WHATSAPP_PHONE_NUMBER_ID = os.getenv('WHATSAPP_PHONE_NUMBER_ID')

# Redis configuration
redis_config = RedisConfig()

# Get queue and idempotency manager
job_queue = get_queue()
idempotency = get_idempotency_manager()


class WhatsAppProducer:
    """
    WhatsApp message producer
    Enqueues jobs to Redis for async processing
    """
    
    def __init__(self):
        self.queue = job_queue
        self.idempotency = idempotency
        self.config = redis_config
    
    def enqueue_invoice_job(self, job_data: dict) -> str:
        """
        Enqueue invoice processing job to Redis
        
        Args:
            job_data: Job payload dictionary
            
        Returns:
            RQ job ID
        """
        message_id = job_data['message_id']
        
        # Check idempotency: have we processed this message already?
        if self.idempotency.is_processed(message_id):
            existing_job_id = self.idempotency.get_job_id(message_id)
            logger.info(
                f"Message {message_id} already processed "
                f"(job: {existing_job_id})"
            )
            return existing_job_id
        
        # Enqueue job with retry configuration
        job = self.queue.enqueue(
            process_invoice_job,
            job_data,
            job_timeout=self.config.default_timeout,
            result_ttl=self.config.result_ttl,
            failure_ttl=self.config.failure_ttl,
            retry=Retry(
                max=self.config.max_retries,
                interval=self.config.retry_delay
            ),
            job_id=f"invoice:{message_id}",
            description=f"Process invoice from {job_data['from_phone']}"
        )
        
        # Mark as processed to prevent duplicates
        self.idempotency.mark_processed(message_id, job.id)
        
        logger.info(
            f"✓ Enqueued job {job.id} for message {message_id} "
            f"from {job_data['from_phone']}"
        )
        
        return job.id
    
    def send_ack_message(self, to_phone: str):
        """
        Send immediate acknowledgment to user
        
        Args:
            to_phone: Recipient phone number
        """
        import requests
        
        headers = {
            'Authorization': f'Bearer {WHATSAPP_API_TOKEN}',
            'Content-Type': 'application/json'
        }
        
        data = {
            'messaging_product': 'whatsapp',
            'to': to_phone,
            'type': 'text',
            'text': {
                'body': '📄 *Invoice Received*\n\nProcessing your invoice...\nYou\'ll receive the GRIR status shortly.'
            }
        }
        
        try:
            response = requests.post(
                f'https://graph.facebook.com/v18.0/{WHATSAPP_PHONE_NUMBER_ID}/messages',
                headers=headers,
                json=data,
                timeout=5
            )
            response.raise_for_status()
            logger.info(f"✓ Sent ACK message to {to_phone}")
        except Exception as e:
            logger.error(f"Failed to send ACK message: {e}")
            # Don't fail the request if ACK fails


# Initialize producer
producer = WhatsAppProducer()


# ============================================================================
# Flask Routes
# ============================================================================

@app.route('/')
def index():
    """Root endpoint"""
    return jsonify({
        'service': 'WhatsApp Invoice Webhook Producer',
        'version': '1.0.0',
        'status': 'running',
        'queue': redis_config.queue_name,
        'endpoints': {
            'webhook': '/webhook',
            'health': '/health',
            'metrics': '/metrics'
        }
    })


@app.route('/webhook', methods=['GET'])
def webhook_verify():
    """
    Webhook verification endpoint for WhatsApp
    Called by Meta/Facebook to verify webhook setup
    """
    mode = request.args.get('hub.mode')
    token = request.args.get('hub.verify_token')
    challenge = request.args.get('hub.challenge')
    
    if mode == 'subscribe' and token == WHATSAPP_VERIFY_TOKEN:
        logger.info("✓ Webhook verified successfully")
        return challenge, 200
    else:
        logger.warning("✗ Webhook verification failed")
        return 'Forbidden', 403


@app.route('/webhook', methods=['POST'])
def webhook_handler():
    """
    Main webhook handler for incoming WhatsApp messages
    MUST respond quickly (< 2 seconds) to avoid timeout
    """
    try:
        data = request.get_json()
        
        if not data:
            return jsonify({'status': 'no data'}), 200
        
        # Log webhook payload (for debugging)
        logger.debug(f"Webhook payload: {json.dumps(data)[:500]}")
        
        # WhatsApp sends multiple entries
        if 'entry' not in data:
            return jsonify({'status': 'ok'}), 200
        
        for entry in data['entry']:
            for change in entry.get('changes', []):
                value = change.get('value', {})
                
                # Get messages
                messages = value.get('messages', [])
                
                for message in messages:
                    # Process message asynchronously
                    handle_message_async(message)
        
        # Return 200 immediately
        return jsonify({'status': 'received'}), 200
        
    except Exception as e:
        logger.error(f"Webhook error: {e}", exc_info=True)
        # Still return 200 to WhatsApp to avoid retries
        return jsonify({'status': 'error', 'message': str(e)}), 200


def handle_message_async(message: dict):
    """
    Handle individual message by enqueuing to Redis
    This runs fast (< 100ms) to avoid blocking webhook
    
    Args:
        message: WhatsApp message object
    """
    try:
        message_type = message.get('type')
        message_id = message.get('id')
        from_phone = message.get('from')
        timestamp = message.get('timestamp')
        
        logger.info(f"Received {message_type} message from {from_phone}")
        
        # Only process document messages (PDFs)
        if message_type != 'document':
            logger.info(f"Ignoring non-document message type: {message_type}")
            # Could send help message here if desired
            return
        
        # Extract document info
        document = message.get('document', {})
        media_id = document.get('id')
        mime_type = document.get('mime_type')
        filename = document.get('filename', 'invoice.pdf')
        
        # Validate PDF
        if mime_type != 'application/pdf':
            logger.warning(f"Invalid file type: {mime_type}")
            # Could send error message to user
            return
        
        # Create job payload
        job_data = {
            'message_id': message_id,
            'from_phone': from_phone,
            'media_id': media_id,
            'filename': filename,
            'timestamp': timestamp,
            'enqueued_at': datetime.utcnow().isoformat()
        }
        
        # Send immediate ACK to user
        producer.send_ack_message(from_phone)
        
        # Enqueue job to Redis (fast operation)
        job_id = producer.enqueue_invoice_job(job_data)
        
        logger.info(
            f"✓ Job enqueued: {job_id} for message {message_id} "
            f"(queue position: {len(job_queue)})"
        )
        
    except Exception as e:
        logger.error(f"Error handling message: {e}", exc_info=True)
        # Don't re-raise - we already returned 200 to WhatsApp


@app.route('/health', methods=['GET'])
def health_check():
    """
    Health check endpoint
    Returns service and Redis queue health
    """
    try:
        redis_health = redis_manager.health_check()
        
        return jsonify({
            'status': 'healthy',
            'service': 'webhook-producer',
            'redis': redis_health,
            'timestamp': datetime.utcnow().isoformat()
        }), 200
        
    except Exception as e:
        return jsonify({
            'status': 'unhealthy',
            'error': str(e),
            'timestamp': datetime.utcnow().isoformat()
        }), 503


@app.route('/metrics', methods=['GET'])
def metrics():
    """
    Metrics endpoint for monitoring
    Returns queue statistics
    """
    try:
        queue_stats = redis_manager.health_check()
        
        # Additional metrics
        queue = get_queue()
        
        return jsonify({
            'queue_name': redis_config.queue_name,
            'queued_jobs': len(queue),
            'started_jobs': queue.started_job_registry.count,
            'finished_jobs': queue.finished_job_registry.count,
            'failed_jobs': queue.failed_job_registry.count,
            'deferred_jobs': queue.deferred_job_registry.count,
            'scheduled_jobs': queue.scheduled_job_registry.count,
            'workers': len(queue.workers),
            'timestamp': datetime.utcnow().isoformat()
        }), 200
        
    except Exception as e:
        return jsonify({
            'error': str(e)
        }), 500


@app.route('/job/<job_id>', methods=['GET'])
def get_job_status(job_id: str):
    """
    Get status of specific job
    
    Args:
        job_id: RQ job ID
    """
    try:
        job = Job.fetch(job_id, connection=redis_manager.get_connection())
        
        return jsonify({
            'job_id': job.id,
            'status': job.get_status(),
            'created_at': job.created_at.isoformat() if job.created_at else None,
            'started_at': job.started_at.isoformat() if job.started_at else None,
            'ended_at': job.ended_at.isoformat() if job.ended_at else None,
            'result': job.result if job.is_finished else None,
            'exc_info': job.exc_info if job.is_failed else None,
            'meta': job.meta
        }), 200
        
    except Exception as e:
        return jsonify({
            'error': f'Job not found: {str(e)}'
        }), 404


# ============================================================================
# Error Handlers
# ============================================================================

@app.errorhandler(Exception)
def handle_error(error):
    """Global error handler"""
    logger.error(f"Unhandled error: {error}", exc_info=True)
    return jsonify({
        'status': 'error',
        'message': str(error)
    }), 500


# ============================================================================
# Startup
# ============================================================================

@app.before_first_request
def startup():
    """Initialize on first request"""
    logger.info("="*60)
    logger.info("WhatsApp Webhook Producer Starting")
    logger.info("="*60)
    logger.info(f"Queue: {redis_config.queue_name}")
    logger.info(f"Redis: {redis_config.host}:{redis_config.port}")
    logger.info(f"Max retries: {redis_config.max_retries}")
    logger.info(f"Job timeout: {redis_config.default_timeout}s")
    logger.info("="*60)
    
    # Test Redis connection
    try:
        health = redis_manager.health_check()
        if health['status'] == 'healthy':
            logger.info("✓ Redis connection healthy")
        else:
            logger.error("✗ Redis connection unhealthy")
    except Exception as e:
        logger.error(f"✗ Redis connection failed: {e}")


if __name__ == '__main__':
    port = int(os.getenv('PORT', 8080))
    debug = os.getenv('FLASK_ENV') == 'development'
    
    logger.info(f"Starting webhook service on port {port}")
    
    app.run(
        host='0.0.0.0',
        port=port,
        debug=debug,
        threaded=True
    )
