#import <Foundation/Foundation.h>
#import <chiaki/session.h>
#import <chiaki/feedbacksender.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

// Offline feasibility test for software-produced actions. No console, pairing,
// host, socket, network thread, model service or physical controller is used.
// Set up just the in-memory state required by the pinned version of libchiaki.
// Run through the same public session setter that PSRemote calls. The sender's
// worker is deliberately never created, so no action can leave this process.
#define REQUIRE(c) do{if(!(c)){fprintf(stderr,"FAIL controller fixture %d: %s\n",__LINE__,#c);exit(1);}}while(0)
static int16_t axis(double value){return (int16_t)lround(fmin(1,fmax(-1,value))*32767);}
static uint8_t trigger(double value){return (uint8_t)lround(fmin(1,fmax(0,value))*255);}

int main(void){@autoreleasepool{
    ChiakiSession *session=calloc(1,sizeof(*session));REQUIRE(session);
    ChiakiStreamConnection *link=&session->stream_connection;
    ChiakiFeedbackSender *sink=&link->feedback_sender;
    ChiakiLog log={0};chiaki_log_init(&log,0,NULL,NULL);sink->log=&log;
    REQUIRE(chiaki_mutex_init(&link->feedback_sender_mutex,false)==CHIAKI_ERR_SUCCESS);
    REQUIRE(chiaki_mutex_init(&sink->state_mutex,false)==CHIAKI_ERR_SUCCESS);
    REQUIRE(chiaki_cond_init(&sink->state_cond)==CHIAKI_ERR_SUCCESS);
    REQUIRE(chiaki_feedback_history_buffer_init(&sink->history_buf,16)==CHIAKI_ERR_SUCCESS);
    ChiakiControllerState idle;chiaki_controller_state_set_idle(&idle);
    sink->controller_state_prev=sink->controller_state_history_prev=sink->controller_state=idle;
    session->controller_state=idle;link->feedback_sender_active=true;
    // A fixed example of structured model output. This is a test vector,
    // not a model invocation. No action is provided by stdin or a network API.
    NSString *fixture=@"{\"buttons\":[\"CROSS\",\"R1\"],\"left\":[-0.5,0.25],\"right\":[1,-1],\"L2\":0.5,\"R2\":1}";
    NSDictionary *obj=[NSJSONSerialization JSONObjectWithData:[fixture dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    REQUIRE(obj);
    ChiakiControllerState command=idle;
    for(NSString *key in obj[@"buttons"]){
        if([key isEqual:@"CROSS"])command.buttons|=CHIAKI_CONTROLLER_BUTTON_CROSS;
        else if([key isEqual:@"R1"])command.buttons|=CHIAKI_CONTROLLER_BUTTON_R1;
        else REQUIRE(false);
    }
    command.left_x=axis([obj[@"left"][0] doubleValue]);command.left_y=axis([obj[@"left"][1] doubleValue]);
    command.right_x=axis([obj[@"right"][0] doubleValue]);command.right_y=axis([obj[@"right"][1] doubleValue]);
    command.l2_state=trigger([obj[@"L2"] doubleValue]);command.r2_state=trigger([obj[@"R2"] doubleValue]);
    REQUIRE(chiaki_session_set_controller_state(session,&command)==CHIAKI_ERR_SUCCESS);
    REQUIRE(chiaki_controller_state_equals(&command,&session->controller_state));
    REQUIRE(chiaki_controller_state_equals(&command,&sink->controller_state));
    REQUIRE(sink->controller_state_changed && sink->history_packet_len>0);
    REQUIRE(sink->controller_state.buttons==(CHIAKI_CONTROLLER_BUTTON_CROSS|CHIAKI_CONTROLLER_BUTTON_R1));
    REQUIRE(sink->controller_state.left_x==-16384 && sink->controller_state.left_y==8192);
    REQUIRE(sink->controller_state.right_x==32767 && sink->controller_state.right_y==-32767);
    REQUIRE(sink->controller_state.l2_state==128 && sink->controller_state.r2_state==255);
    size_t pressed=sink->history_packet_len;
    for(int n=0;n<120;n++){
        REQUIRE(chiaki_session_set_controller_state(session,&command)==CHIAKI_ERR_SUCCESS);
    }
    REQUIRE(sink->history_packet_len==pressed);
    REQUIRE(chiaki_session_set_controller_state(session,&idle)==CHIAKI_ERR_SUCCESS);
    REQUIRE(chiaki_controller_state_equals(&idle,&session->controller_state));
    REQUIRE(chiaki_controller_state_equals(&idle,&sink->controller_state));
    REQUIRE(sink->history_packet_len>pressed && sink->takion==NULL);
    printf("PASS offline controller: CROSS+R1, both sticks, L2/R2, 120 unchanged states, neutral release; history %zu -> %zu, no transport\n",pressed,sink->history_packet_len);
    link->feedback_sender_active=false;
    chiaki_feedback_history_buffer_fini(&sink->history_buf);
    chiaki_cond_fini(&sink->state_cond);chiaki_mutex_fini(&sink->state_mutex);
    chiaki_mutex_fini(&link->feedback_sender_mutex);free(session);
    return 0;
}}
