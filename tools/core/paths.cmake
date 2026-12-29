# Keep __FILE__ readable without embedding a local home directory in binaries.
if(APPLE AND CMAKE_C_COMPILER_ID MATCHES "Clang")
    add_compile_options("-ffile-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=.")
endif()
