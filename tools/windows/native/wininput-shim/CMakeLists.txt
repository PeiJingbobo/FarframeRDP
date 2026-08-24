cmake_minimum_required(VERSION 3.24)

project(FarframeToolsWinInputShim LANGUAGES C CXX)

include(CTest)

add_library(farframe_wininput_shim STATIC
    src/wininput_shim.cpp
)
target_include_directories(farframe_wininput_shim
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/src
)
target_compile_features(farframe_wininput_shim PUBLIC cxx_std_20)

add_executable(farframe-tools-ptp
    src/main.cpp
)
target_link_libraries(farframe-tools-ptp PRIVATE farframe_wininput_shim)
target_compile_features(farframe-tools-ptp PRIVATE cxx_std_20)
set_target_properties(farframe-tools-ptp PROPERTIES OUTPUT_NAME "farframe-tools-ptp")

if(WIN32)
    target_link_libraries(farframe_wininput_shim PRIVATE user32)
    target_link_libraries(farframe-tools-ptp PRIVATE wtsapi32)
    target_compile_definitions(farframe_wininput_shim
        PRIVATE
            NOMINMAX
            UNICODE
            _UNICODE
            WIN32_LEAN_AND_MEAN
            WINVER=0x0A00
            _WIN32_WINNT=0x0A00
            # The pre-release PTP exports are intentionally resolved at runtime.
            NTDDI_VERSION=0x0A000006
    )
endif()

function(farframe_wis_warnings target)
    if(MSVC)
        target_compile_options(${target} PRIVATE /W4 /WX /permissive- /EHsc)
    else()
        target_compile_options(${target} PRIVATE -Wall -Wextra -Wpedantic -Werror)
    endif()
endfunction()

farframe_wis_warnings(farframe_wininput_shim)
farframe_wis_warnings(farframe-tools-ptp)

if(BUILD_TESTING)
    add_executable(farframe_wininput_shim_tests
        tests/wininput_shim_tests.cpp
    )
    target_link_libraries(farframe_wininput_shim_tests PRIVATE farframe_wininput_shim)
    target_include_directories(farframe_wininput_shim_tests PRIVATE src)
    target_compile_features(farframe_wininput_shim_tests PRIVATE cxx_std_20)
    farframe_wis_warnings(farframe_wininput_shim_tests)

    # A C translation unit is compiled to ensure the public ABI remains C.
    add_library(farframe_wininput_shim_c_abi_compile OBJECT
        tests/c_abi_compile.c
    )
    target_include_directories(farframe_wininput_shim_c_abi_compile
        PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include
    )

    add_test(NAME farframe_wininput_shim_tests COMMAND farframe_wininput_shim_tests)
    add_test(NAME farframe_tools_ptp_help COMMAND farframe-tools-ptp --help)
    add_test(NAME farframe_tools_ptp_missing_confirmation
        COMMAND farframe-tools-ptp lifecycle --iterations 1)
    set_tests_properties(farframe_tools_ptp_missing_confirmation PROPERTIES WILL_FAIL TRUE)
    add_test(NAME farframe_tools_ptp_zero_iterations
        COMMAND farframe-tools-ptp lifecycle --iterations 0 --yes)
    set_tests_properties(farframe_tools_ptp_zero_iterations PROPERTIES WILL_FAIL TRUE)
    add_test(NAME farframe_tools_ptp_iteration_limit
        COMMAND farframe-tools-ptp lifecycle --iterations 10001 --yes)
    set_tests_properties(farframe_tools_ptp_iteration_limit PROPERTIES WILL_FAIL TRUE)
endif()
