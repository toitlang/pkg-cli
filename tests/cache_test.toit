// Copyright (C) 2023 Toitware ApS.
// Use of this source code is governed by a Zero-Clause BSD license that can
// be found in the tests/LICENSE file.

import cli.cache
import host.directory
import host.file
import system
import monitor
import expect show *

main:
  test-file-cache
  test-dir-cache
  test-remove
  test-long-key
  test-read-only

test-file-cache:
  cache-dir := directory.mkdtemp "/tmp/cache_test-"
  try:
    c := cache.Cache --app-name="test" --path=cache-dir

    key := "key"
    expect-not (c.contains key)
    value := c.get key: | store/cache.FileStore |
      store.save #[1, 2, 3]
    expect-equals value #[1, 2, 3]

    value = c.get key: | store |
      throw "Should not be called"
    expect-equals value #[1, 2, 3]

    path := c.get-file-path key: | store |
      throw "Should not be called"
    expect-equals path "$cache-dir/key"
    content := file.read-contents path
    expect-equals content #[1, 2, 3]

    key2 := "dir/nested/many/levels/key2"
    expect-not (c.contains key2)
    key2-path := c.get-file-path key2
    expect-equals "$cache-dir/$key2" key2-path
    expect-not (file.is-file key2-path)

    value2 := c.get key2: | store/cache.FileStore |
      store.save #[4, 5, 6]
    expect-equals value2 #[4, 5, 6]

    value2 = c.get key2: | store |
      throw "Should not be called"
    expect-equals value2 #[4, 5, 6]

    path = c.get-file-path key2
    expect-equals "$cache-dir/$key2" path

    path2 := c.get-file-path key2: | store |
      throw "Should not be called"
    expect-equals path2 "$cache-dir/$key2"
    content2 := file.read-contents path2
    expect-equals content2 #[4, 5, 6]

    // Make sure we didn't leave any temporary directories behind.
    dir-streamer := directory.DirectoryStream cache-dir
    dir-entries := {}
    while entry := dir-streamer.next:
      dir-entries.add entry

    key3 := "dir/key3"
    path = c.get-directory-path key3
    expect-equals "$cache-dir/$key3" path

    expect-not (c.contains key3)
    value3 := c.get key3: | store/cache.FileStore |
      store.with-tmp-directory: | tmp-dir |
        tmp-file := "$tmp-dir/file"
        write-content --path=tmp-file --content=#[7, 8, 9]
        store.move tmp-file
    expect-equals value3 #[7, 8, 9]

    value3 = c.get key3: | store |
      throw "Should not be called"
    expect-equals value3 #[7, 8, 9]

    key4 := "dir/key4"
    expect-not (c.contains key4)
    value4 := c.get key4: | store/cache.FileStore |
      store.with-tmp-directory: | tmp-dir |
        tmp-file := "$tmp-dir/file"
        write-content --path=tmp-file --content=#[10, 11, 12]
        store.copy tmp-file
    expect-equals value4 #[10, 11, 12]

    value4 = c.get key4: | store |
      throw "Should not be called"
    expect-equals value4 #[10, 11, 12]

    // Note that key5 will not get any value, and there should not be
    // any directory for it.
    key5 := "dir2/key5"
    expect-not (c.contains key5)
    expect-throw "fail": c.get key5: | store/cache.FileStore |
      throw "fail"
    expect-not (c.contains key5)

    // If a move/copy fails, the key doesn't get a value.
    exception := catch: c.get key5: | store/cache.FileStore |
      store.with-tmp-directory: | tmp-dir |
        tmp-file := "$tmp-dir/file"
        // Doesn't exist.
        store.move tmp-file
    expect-not-null exception
    expect-not (c.contains key5)

    exception = catch: c.get key5: | store/cache.FileStore |
      store.with-tmp-directory: | tmp-dir |
        tmp-file := "$tmp-dir/file"
        // Doesn't exist.
        store.copy tmp-file
    expect-not-null exception
    expect-not (c.contains key5)

    // However, as soon as a `store` is successful, the first value
    // sticks.
    key6 := "dir/key6"
    expect-not (c.contains key6)
    exception = catch: c.get key6: | store/cache.FileStore |
      store.save #[13, 14, 15]
      store.save #[16, 17, 18]
    expect (exception.starts-with "Already saved")
    value6 := c.get key6: | store/cache.FileStore |
      throw "Should not be called"
    expect-equals value6 #[13, 14, 15]

    // Test concurrent cache access.

    // Incremented, when the task is allowed to save the cache value.
    semaphore1 := monitor.Semaphore
    // Incremented, when the task has finished writing the cache value.
    semaphore2 := monitor.Semaphore

    key7 := "dir/key7"
    task::
      c.get key7: | store/cache.FileStore |
        semaphore1.down
        store.save #[19, 20, 21]
        sleep --ms=1

    semaphore1.up
    value7 := c.get key7: | store/cache.FileStore |
      unreachable

    // The first task wins.
    expect-equals value7 #[19, 20, 21]

    // Test concurrent access with copy.
    key9 := "dir/key9"
    task::
      c.get key9: | store/cache.FileStore |
        semaphore1.down
        sleep --ms=1
        store.with-tmp-directory: | tmp-dir |
          tmp-file := "$tmp-dir/file"
          write-content --path=tmp-file --content=#[31, 32, 33]
          store.copy tmp-file

    semaphore1.up
    value9 := c.get key9: | store/cache.FileStore |
      store.with-tmp-directory: | tmp-dir |
        tmp-file := "$tmp-dir/file"
        write-content --path=tmp-file --content=#[34, 35, 36]
        store.copy tmp-file

    // The first task wins.
    expect-equals value9 #[31, 32, 33]

    // Test concurrent access with move.
    key11 := "dir/key11"
    task::
      c.get key11: | store/cache.FileStore |
        semaphore1.down
        sleep --ms=1
        store.with-tmp-directory: | tmp-dir |
          tmp-file := "$tmp-dir/file"
          write-content --path=tmp-file --content=#[43, 44, 45]
          store.move tmp-file

    semaphore1.up
    value11 := c.get key11: | store/cache.FileStore |
      store.with-tmp-directory: | tmp-dir |
        tmp-file := "$tmp-dir/file"
        write-content --path=tmp-file --content=#[46, 47, 48]
        store.move tmp-file

    // The first task wins.
    expect-equals value11 #[43, 44, 45]

    expect-equals 2 dir-entries.size
    expect (dir-entries.contains "key")
    expect (dir-entries.contains "dir")

    key12 := "dir/key12"
    expect-not (c.contains key12)
    value12 := c.update key12: | path/string store/cache.FileStore |
      expect-not (file.is-file path)
      store.save #[49, 50, 51]
    expect-equals value12 #[49, 50, 51]

    value12 = c.get key12: | store |
      throw "Should not be called"
    expect-equals value12 #[49, 50, 51]

    value12 = c.update key12: | path/string store |
      old := file.read-contents path
      expect-equals old #[49, 50, 51]
      store.save #[52, 53, 54]
    expect-equals value12 #[52, 53, 54]

    value12 = c.update key12: | path/string store |
      old := file.read-contents path
      expect-equals old #[52, 53, 54]
      // Not required to save anything.
    expect-equals value12 #[52, 53, 54]

    in-update-semaphore := monitor.Semaphore
    continue-semaphore := monitor.Semaphore
    task::
      value12-in-task := c.update key12: | path/string store/cache.FileStore |
        old := file.read-contents path
        expect-equals old #[52, 53, 54]
        in-update-semaphore.up
        // continue-semaphore.down
        sleep --ms=10
        store.save #[55, 56, 57]
      expect-equals value12-in-task #[55, 56, 57]

    in-update-semaphore.down
    // Get doesn't wait for any update to finish.
    value12 = c.get key12: | store |
      throw "Should not be called"
    expect-equals value12 #[52, 53, 54]

    continue-semaphore.up
    value12 = c.update key12: | path/string store/cache.FileStore |
      old := file.read-contents path
      expect-equals old #[55, 56, 57]
      store.save #[58, 59, 60]
    expect-equals value12 #[58, 59, 60]

  finally:
    directory.rmdir --recursive cache-dir


write-content --path/string --content/ByteArray:
  stream := file.Stream.for-write path
  stream.out.write content
  stream.close

test-dir-cache:
  cache-dir := directory.mkdtemp "/tmp/cache_test-"
  try:
    c := cache.Cache --app-name="test" --path=cache-dir

    // Test 'move' of the tmp directory.
    key := "key"
    expect-not (c.contains key)
    value := c.get-directory-path key: | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        store.move dir
    expect-equals value "$cache-dir/$key"

    value = c.get-directory-path key: | store |
      throw "Should not be called"
    expect-equals value "$cache-dir/$key"

    // Test 'copy' of the tmp directory.
    key2 := "key2"
    expect-not (c.contains key2)
    value2 := c.get-directory-path key2: | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        write-content --path="$dir/file" --content=#[1, 2, 3]
        store.move dir
    expect-equals value2 "$cache-dir/$key2"
    expect-equals #[1, 2, 3] (file.read-contents "$value2/file")

    // Test nested directories.
    key3 := "dir/key3"
    expect-not (c.contains key3)
    value3 := c.get-directory-path key3: | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        write-content --path="$dir/file" --content=#[4, 5, 6]
        store.move dir
    expect-equals value3 "$cache-dir/$key3"
    expect-equals #[4, 5, 6] (file.read-contents "$value3/file")

    // Test concurrent accesses to the cache.

    // Incremented, when the task is allowed to save the cache value.
    semaphore1 := monitor.Semaphore

    key4 := "dir/key4"
    task::
      c.get-directory-path key4: | store/cache.DirectoryStore |
        semaphore1.down
        sleep --ms=1
        store.with-tmp-directory: | dir |
          write-content --path="$dir/file" --content=#[7, 8, 9]
          store.move dir

    semaphore1.up
    value4 := c.get-directory-path key4: | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        write-content --path="$dir/file" --content=#[10, 11, 12]
        store.move dir

    expect-equals value4 "$cache-dir/$key4"
    // The first task wins.
    expect-equals #[7, 8, 9] (file.read-contents "$value4/file")

    // Make sure we didn't leave any temporary directories behind.
    dir-streamer := directory.DirectoryStream cache-dir
    dir-entries := {}
    while entry := dir-streamer.next:
      dir-entries.add entry

    expect-equals 3 dir-entries.size
    expect (dir-entries.contains "key")
    expect (dir-entries.contains "key2")
    expect (dir-entries.contains "dir")

  finally:
    directory.rmdir --recursive cache-dir

test-remove:
  cache-dir := directory.mkdtemp "/tmp/cache_test-"
  try:
    c := cache.Cache --app-name="test" --path=cache-dir

    // Removing a non-existing entry is a no-op.
    c.remove "missing"

    // Remove a file entry.
    file-key := "file-key"
    c.get file-key: | store/cache.FileStore | store.save #[1, 2, 3]
    expect (c.contains file-key)
    c.remove file-key
    expect-not (c.contains file-key)

    // Remove a directory entry.
    dir-key := "dir-key"
    c.get-directory-path dir-key: | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        write-content --path="$dir/file" --content=#[4, 5, 6]
        store.move dir
    expect (c.contains dir-key)
    c.remove dir-key
    expect-not (c.contains dir-key)

    // Remove a nested directory entry, then recreate it.
    nested-key := "nested/dir-key"
    c.get-directory-path nested-key: | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        write-content --path="$dir/file" --content=#[7, 8, 9]
        store.move dir
    expect (c.contains nested-key)
    c.remove nested-key
    expect-not (c.contains nested-key)

    c.get-directory-path nested-key: | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        write-content --path="$dir/file" --content=#[10, 11, 12]
        store.move dir
    expect (c.contains nested-key)
    nested-path := c.get-directory-path nested-key
    expect-equals #[10, 11, 12] (file.read-contents "$nested-path/file")

  finally:
    directory.rmdir --recursive cache-dir

test-long-key:
  cache-dir := directory.mkdtemp "/tmp/cache_test-"
  try:
    c := cache.Cache --app-name="test" --path=cache-dir

    // Each segment is short enough for the name of a file, but the whole key isn't.
    long-key := (List 10 "0123456789012345678901234567890123456789").join "/"

    value := c.get "$long-key/file": | store/cache.FileStore |
      store.save #[1, 2, 3]
    expect-equals #[1, 2, 3] value

    dir-path := c.get-directory-path "$long-key/dir": | store/cache.DirectoryStore |
      store.with-tmp-directory: | dir |
        write-content --path="$dir/file" --content=#[4, 5, 6]
        store.move dir
    expect-equals #[4, 5, 6] (file.read-contents "$dir-path/file")
  finally:
    directory.rmdir --recursive cache-dir

test-read-only:
  // Windows doesn't have read-only directories in this sense.
  if system.platform == system.PLATFORM-WINDOWS: return

  cache-dir := directory.mkdtemp "/tmp/cache_test-"
  try:
    c := cache.Cache --app-name="test" --path=cache-dir

    value := c.get "key": | store/cache.FileStore |
      store.with-tmp-directory: | dir |
        // For example, extracted from an archive with a read-only directory.
        directory.mkdir "$dir/read-only"
        write-content --path="$dir/read-only/file" --content=#[1, 2, 3]
        file.chmod "$dir/read-only" 0b101_101_101
        store.save (file.read-contents "$dir/read-only/file")
    expect-equals #[1, 2, 3] value

    // The temporary directory must be gone.
    stream := directory.DirectoryStream cache-dir
    expect-equals "key" stream.next
    expect-null stream.next
    stream.close
  finally:
    directory.rmdir --recursive --force cache-dir
