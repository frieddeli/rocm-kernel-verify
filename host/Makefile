# Build the capture library. It needs the HIP headers, not a GPU.
ROCM ?= /opt/rocm
CXX  ?= g++
WARN ?= -Wall -Wextra
CXXFLAGS ?= -O2 -fPIC -std=c++17 $(WARN) -I$(ROCM)/include \
            -D__HIP_PLATFORM_AMD__

librkv_capture.so: rkv_capture.cpp
	$(CXX) $(CXXFLAGS) -shared -o $@ $< -ldl

# Compile against a stub of the HIP declarations, for a machine with no
# ROCm. It proves the file still compiles; it cannot be run.
#
# `-Werror`, because a warning here was missed once and it was a real bug:
# two `censusOf` calls sat outside the `if` that was meant to guard them,
# so a failed instantiate still emitted a node census. The compiler said
# so, under `-Wmisleading-indentation`, and nothing made that stop the
# build.
#
# The stub must declare what the real header declares, not what is
# convenient. Three hooks had the wrong parameter types -- an `unsigned`
# where HIP takes an enum, a `const` pointer where HIP takes a plain one --
# and the stub agreed with all three, so this target passed while the real
# build could not even compile.
check:
	$(CXX) -O2 -fPIC -std=c++17 $(WARN) -Werror -Itest/hip_stub \
	    -shared -o /tmp/librkv_capture_check.so rkv_capture.cpp -ldl
	@echo "rkv_capture.cpp compiles clean"

clean:
	rm -f librkv_capture.so

.PHONY: check clean
