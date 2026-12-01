# frozen_string_literal: true

require "active_support/structured_event_subscriber"

module ActiveJob
  class StructuredEventSubscriber < ActiveSupport::StructuredEventSubscriber # :nodoc:
    def enqueue(event)
      emit_event_lazily("active_job.enqueued") do
        job = event.payload[:job]
        adapter = event.payload[:adapter]
        exception = event.payload[:exception_object] || job.enqueue_error
        payload = {
          job_class: job.class.name,
          job_id: job.job_id,
          queue: job.queue_name,
          adapter: ActiveJob.adapter_name(adapter),
          aborted: event.payload[:aborted],
        }

        if exception
          payload[:exception_class] = exception.class.name
          payload[:exception_message] = exception.message
        end

        if job.class.log_arguments?
          payload[:arguments] = job.arguments
        end

        payload
      end
    end

    def enqueue_at(event)
      emit_event_lazily("active_job.enqueued_at") do
        job = event.payload[:job]
        adapter = event.payload[:adapter]
        exception = event.payload[:exception_object] || job.enqueue_error
        payload = {
          job_class: job.class.name,
          job_id: job.job_id,
          queue: job.queue_name,
          scheduled_at: job.scheduled_at,
          adapter: ActiveJob.adapter_name(adapter),
          aborted: event.payload[:aborted],
        }

        if exception
          payload[:exception_class] = exception.class.name
          payload[:exception_message] = exception.message
        end

        if job.class.log_arguments?
          payload[:arguments] = job.arguments
        end

        payload
      end
    end

    def enqueue_all(event)
      emit_event_lazily("active_job.bulk_enqueued") do
        jobs = event.payload[:jobs]
        adapter = event.payload[:adapter]
        enqueued_count = event.payload[:enqueued_count].to_i
        failed_count = jobs.size - enqueued_count

        {
          adapter: ActiveJob.adapter_name(adapter),
          job_count: jobs.size,
          enqueued_count: enqueued_count,
          failed_enqueue_count: failed_count,
          enqueued_classes: jobs.filter_map do |job|
            job.class.name if jobs.count == enqueued_count || job.successfully_enqueued?
          end.tally,
        }
      end
    end

    def perform_start(event)
      emit_event_lazily("active_job.started") do
        job = event.payload[:job]
        adapter = event.payload[:adapter]
        payload = {
          job_class: job.class.name,
          job_id: job.job_id,
          queue: job.queue_name,
          adapter: ActiveJob.adapter_name(adapter),
          enqueued_at: job.enqueued_at&.getutc&.iso8601(9),
        }
        if job.class.log_arguments?
          payload[:arguments] = job.arguments
        end
        payload
      end
    end

    def perform(event)
      emit_event_lazily("active_job.completed") do
        job = event.payload[:job]
        exception = event.payload[:exception_object]
        adapter = event.payload[:adapter]
        payload = {
          job_class: job.class.name,
          job_id: job.job_id,
          queue: job.queue_name,
          adapter: ActiveJob.adapter_name(adapter),
          aborted: event.payload[:aborted],
          duration: event.duration.round(2),
        }

        if exception
          payload[:exception_class] = exception.class.name
          payload[:exception_message] = exception.message
          payload[:exception_backtrace] = exception.backtrace
        end

        payload
      end
    end

    def enqueue_retry(event)
      emit_event_lazily("active_job.retry_scheduled") do
        job = event.payload[:job]
        exception = event.payload[:error]
        wait = event.payload[:wait]

        {
          job_class: job.class.name,
          job_id: job.job_id,
          executions: job.executions,
          wait_seconds: wait.to_i,
          exception_class: exception&.class&.name,
          exception_message: exception&.message,
        }
      end
    end

    def retry_stopped(event)
      emit_event_lazily("active_job.retry_stopped") do
        job = event.payload[:job]
        exception = event.payload[:error]

        {
          job_class: job.class.name,
          job_id: job.job_id,
          executions: job.executions,
          exception_class: exception.class.name,
          exception_message: exception.message,
        }
      end
    end

    def discard(event)
      emit_event_lazily("active_job.discarded") do
        job = event.payload[:job]
        exception = event.payload[:error]

        {
          job_class: job.class.name,
          job_id: job.job_id,
          exception_class: exception.class.name,
          exception_message: exception.message,
        }
      end
    end

    def interrupt(event)
      emit_event_lazily("active_job.interrupt") do
        job = event.payload[:job]
        description = event.payload[:description]
        reason = event.payload[:reason]

        {
          job_class: job.class.name,
          job_id: job.job_id,
          description: description,
          reason: reason,
        }
      end
    end

    def resume(event)
      emit_event_lazily("active_job.resume") do
        job = event.payload[:job]
        description = event.payload[:description]

        {
          job_class: job.class.name,
          job_id: job.job_id,
          description: description,
        }
      end
    end

    def step_skipped(event)
      emit_event_lazily("active_job.step_skipped") do
        job = event.payload[:job]
        step = event.payload[:step]

        {
          job_class: job.class.name,
          job_id: job.job_id,
          step: step.name,
        }
      end
    end

    def step_started(event)
      emit_event_lazily("active_job.step_started") do
        job = event.payload[:job]
        step = event.payload[:step]

        {
          job_class: job.class.name,
          job_id: job.job_id,
          step: step.name,
          cursor: step.cursor,
          resumed: step.resumed?,
        }
      end
    end

    def step(event)
      emit_event_lazily("active_job.step") do
        job = event.payload[:job]
        step = event.payload[:step]
        exception = event.payload[:exception_object]
        payload = {
          job_class: job.class.name,
          job_id: job.job_id,
          step: step.name,
          cursor: step.cursor,
          interrupted: event.payload[:interrupted],
          duration: event.duration.round(2),
        }

        if exception
          payload[:exception_class] = exception.class.name
          payload[:exception_message] = exception.message
        end

        payload
      end
    end
  end
end

ActiveJob::StructuredEventSubscriber.attach_to :active_job
