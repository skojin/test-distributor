require "./timings"

module Slices
  def self.update_results(db : DB::Database, *, run_id : String, slice_index : Int32, failed_files : Array(String), timings : Hash(String, Int64)) : Int32?
    row = db.query_one?(
      "SELECT s.id, s.run_attempt FROM slices s " \
      "JOIN runs r ON r.id = s.run_id " \
      "WHERE r.run_key = ? AND s.slice_index = ?",
      run_id, slice_index, as: {Int64, Int32}
    )
    return unless row

    slice_id, run_attempt = row

    new_failed = failed_files.map { |f| Timings.normalize_path(f) }.to_set
    normalized_timings = timings.map { |path, ms| {Timings.normalize_path(path), ms} }.to_h

    current = {} of String => {failed: Int32, flaky_attempt: Int32}
    db.query("SELECT file_path, failed, flaky_attempt FROM slice_files WHERE slice_id = ?", slice_id) do |rs|
      rs.each do
        path = rs.read(String)
        failed = rs.read(Int32)
        flaky_attempt = rs.read(Int32)
        next unless normalized_timings.has_key?(path)
        current[path] = {failed: failed, flaky_attempt: flaky_attempt}
      end
    end

    old_failed = current.select { |_, v| v[:failed] == 1 }.keys.to_set
    old_flaky = current.select { |_, v| v[:flaky_attempt] > 0 }.keys.to_set

    resolved_failures = old_failed - new_failed
    new_failures = new_failed - old_failed

    new_flaky = if run_attempt == 0
                  old_flaky
                else
                  old_flaky | resolved_failures | new_failures
                end

    newly_flaky = (new_flaky - old_flaky).to_a
    Timings.save_flaky_at(db, newly_flaky) unless newly_flaky.empty?
    newly_flaky_set = newly_flaky.to_set

    db.transaction do |tx|
      conn = tx.connection
      current.each do |path, old|
        failed = new_failed.includes?(path) ? 1 : 0
        flaky_attempt = if newly_flaky_set.includes?(path)
                          if resolved_failures.includes?(path)
                            run_attempt
                          elsif new_failures.includes?(path)
                            run_attempt + 1
                          else
                            old[:flaky_attempt]
                          end
                        else
                          old[:flaky_attempt]
                        end
        duration = normalized_timings[path]? || 0_i64

        next if failed == old[:failed] && flaky_attempt == old[:flaky_attempt] && duration == 0

        conn.exec("UPDATE slice_files SET failed = ?, flaky_attempt = ?, duration_ms = ? WHERE slice_id = ? AND file_path = ?",
          failed, flaky_attempt, duration, slice_id, path)
      end

      conn.exec("UPDATE slices SET run_attempt = run_attempt + 1 WHERE id = ?", slice_id)
    end

    run_attempt
  end
end
