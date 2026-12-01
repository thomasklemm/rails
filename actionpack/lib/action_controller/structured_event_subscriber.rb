# frozen_string_literal: true

module ActionController
  class StructuredEventSubscriber < ActiveSupport::StructuredEventSubscriber # :nodoc:
    INTERNAL_PARAMS = %w(controller action format _method only_path).freeze

    class_attribute :_rescue_from_event_backtrace, instance_accessor: false, default: nil # :nodoc:

    def start_processing(event)
      emit_event_lazily("action_controller.request_started") do
        payload = event.payload
        params = {}
        payload[:params].each_pair do |k, v|
          params[k] = v unless INTERNAL_PARAMS.include?(k)
        end
        format = payload[:format]
        format = format.name.upcase if format.is_a?(Symbol)
        format = "*/*" if format.nil?

        {
          controller: payload[:controller],
          action: payload[:action],
          format:,
          params:,
        }
      end
    end

    def process_action(event)
      emit_event_lazily("action_controller.request_completed") do
        payload = event.payload
        status = payload[:status]

        if status.nil? && (exception_class_name = payload[:exception]&.first)
          status = ActionDispatch::ExceptionWrapper.status_code_for_exception(exception_class_name)
        end

        {
          controller: payload[:controller],
          action: payload[:action],
          status: status,
          **additions_for(payload),
          duration_ms: event.duration.round(2),
          gc_time_ms: event.gc_time.round(1),
        }.compact
      end
    end

    def halted_callback(event)
      emit_event_lazily("action_controller.callback_halted") do
        { filter: event.payload[:filter] }
      end
    end

    def rescue_from_callback(event)
      emit_event_lazily("action_controller.rescue_from_handled") do
        exception = event.payload[:exception]

        if self.class._rescue_from_event_backtrace == :array
          exception_backtrace = exception.backtrace
        else
          exception_backtrace = exception.backtrace&.first
          exception_backtrace = exception_backtrace&.delete_prefix("#{Rails.root}/") if defined?(Rails.root) && Rails.root
        end

        {
          exception_class: exception.class.name,
          exception_message: exception.message,
          exception_backtrace:,
        }
      end
    end

    def send_file(event)
      emit_event_lazily("action_controller.file_sent") do
        { path: event.payload[:path], duration_ms: event.duration.round(1) }
      end
    end

    def redirect_to(event)
      emit_event_lazily("action_controller.redirected") do
        { location: event.payload[:location] }
      end
    end

    def send_data(event)
      emit_event_lazily("action_controller.data_sent") do
        { filename: event.payload[:filename], duration_ms: event.duration.round(1) }
      end
    end

    def open_redirect(event)
      emit_event_lazily("action_controller.open_redirect") do
        payload = event.payload

        {
          location: payload[:location],
          request_method: payload[:request]&.method,
          request_path: payload[:request]&.path,
          stacktrace: payload[:stack_trace],
        }
      end
    end

    def unpermitted_parameters(event)
      unpermitted_keys = event.payload[:keys]
      context = event.payload[:context]

      emit_debug_event("action_controller.unpermitted_parameters",
        unpermitted_keys:,
        context: context.except(:request)
      )
    end
    debug_only :unpermitted_parameters

    def csrf_token_fallback(event)
      emit_csrf_event "action_controller.csrf_token_fallback", event.payload
    end

    def csrf_request_blocked(event)
      emit_csrf_event "action_controller.csrf_request_blocked", event.payload
    end

    def csrf_javascript_blocked(event)
      emit_csrf_event "action_controller.csrf_javascript_blocked", event.payload
    end

    private def emit_csrf_event(name, payload)
      emit_event_lazily(name) do
        {
          controller: payload[:controller],
          action: payload[:action],
          sec_fetch_site: payload[:sec_fetch_site],
          message: payload[:message],
        }
      end
    end

    def write_fragment(event)
      fragment_cache(__method__, event)
    end

    def read_fragment(event)
      fragment_cache(__method__, event)
    end

    def exist_fragment?(event)
      fragment_cache(__method__, event)
    end

    def expire_fragment(event)
      fragment_cache(__method__, event)
    end

    private
      def fragment_cache(method_name, event)
        emit_event_lazily("action_controller.fragment_cache") do
          {
            method: "#{method_name}",
            key: ActiveSupport::Cache.expand_cache_key(event.payload[:key] || event.payload[:path]),
            duration_ms: event.duration.round(1)
          }
        end
      end

      def additions_for(payload)
        payload.slice(:view_runtime, :db_runtime, :queries_count, :cached_queries_count)
      end
  end
end

ActionController::StructuredEventSubscriber.attach_to :action_controller
