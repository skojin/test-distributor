module Retention
  @@slices_days = 14
  @@timings_days = 365

  def self.init_config
    @@slices_days = ENV.fetch("TD_RETENTION_DAYS", "14").to_i
    @@timings_days = ENV.fetch("TD_RETENTION_TIMINGS_DAYS", "365").to_i
  end

  def self.init
    init_config

    spawn do
      loop do
        cleanup
        sleep 1.hour
      end
    end
  end

  def self.cleanup
    Projects.each do |project|
      cleanup_db(project.db)
    end
  rescue ex
    Log.error { "Retention cleanup failed: #{ex.message}" }
  end

  def self.cleanup_db(db : DB::Database)
    if @@slices_days > 0
      cutoff = (Time.utc - @@slices_days.days).to_s("%F %T")
      db.exec("PRAGMA foreign_keys = ON")
      deleted = db.exec("DELETE FROM runs WHERE created_at < ?", cutoff).rows_affected
      Log.info { "Retention: deleted #{deleted} runs older than #{@@slices_days}d" } if deleted > 0

      recalculated = db.exec(
        "UPDATE file_timings SET flaky_count = (" \
        "  SELECT COUNT(DISTINCT s.run_id) FROM slice_files sf" \
        "  JOIN slices s ON s.id = sf.slice_id" \
        "  WHERE sf.file_path = file_timings.file_path AND sf.flaky_attempt > 0" \
        ") WHERE flaky_count > 0"
      ).rows_affected

      nullified = db.exec(
        "UPDATE file_timings SET flaky_at = NULL WHERE flaky_at IS NOT NULL AND flaky_count = 0"
      ).rows_affected
    end

    if @@timings_days > 0
      cutoff = (Time.utc - @@timings_days.days).to_s("%F %T")
      deleted = db.exec("DELETE FROM file_timings WHERE updated_at < ?", cutoff).rows_affected
      Log.info { "Retention: deleted #{deleted} timing rows older than #{@@timings_days}d" } if deleted > 0
    end
  end
end
